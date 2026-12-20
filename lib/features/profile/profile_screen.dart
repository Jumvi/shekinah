import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/theme.dart';
import '../../core/config.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../models/models.dart';
import '../attendance/browser_punch.dart';

/// Photo d'un membre de l'équipe, ou son initiale.
class UserAvatar extends ConsumerWidget {
  const UserAvatar({super.key, required this.uid, required this.name, this.radius = 17});

  final String uid;
  final String name;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo = ref.watch(userPhotoProvider(uid)).valueOrNull;
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.infoSoft,
      foregroundImage: photo == null ? null : MemoryImage(photo),
      child: Text(name.isEmpty ? '?' : name[0], style: TextStyle(color: AppColors.info, fontSize: radius * 0.9)),
    );
  }
}

/// Le code de pointage et le téléphone ne se changent qu'après avoir saisi son mot de passe : la
/// session de la caisse reste souvent ouverte. Le serveur fait la même vérification.
Future<bool> confirmPassword(BuildContext context, WidgetRef ref) async {
  if (ref.read(isDemoProvider)) return true;
  final user = FirebaseAuth.instance.currentUser;
  if (user?.email == null) return false;
  final last = user!.metadata.lastSignInTime;
  if (last != null && DateTime.now().difference(last).abs() < const Duration(minutes: 5)) return true;
  final controller = TextEditingController();
  final password = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Votre mot de passe'),
      content: TextField(
        controller: controller,
        autofocus: true,
        obscureText: true,
        decoration: const InputDecoration(labelText: 'Mot de passe'),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Continuer')),
      ],
    ),
  );
  if (password == null || password.isEmpty || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: user.email!, password: password));
    await user.getIdToken(true);
    return true;
  } on FirebaseAuthException catch (e) {
    messenger.showSnackBar(SnackBar(
      content: Text(e.code == 'network-request-failed' ? 'Pas de connexion internet.' : 'Mot de passe incorrect.'),
      backgroundColor: AppColors.danger,
    ));
    return false;
  }
}

/// Profil d'un membre de l'équipe : identité, photo, code de pointage et téléphone.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _last, _middle, _first, _phone;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final me = ref.read(meProvider);
    // Compte créé avec un nom complet : on propose « prénom nom ».
    final parts = me.name.trim().split(RegExp(r'\s+'));
    final known = me.lastName.isNotEmpty;
    _last = TextEditingController(text: known ? me.lastName : (parts.length > 1 ? parts.last : me.name));
    _middle = TextEditingController(text: me.middleName);
    _first = TextEditingController(
        text: known ? me.firstName : (parts.length > 1 ? parts.sublist(0, parts.length - 1).join(' ') : ''));
    _phone = TextEditingController(text: me.phone);
  }

  @override
  void dispose() {
    for (final c in [_last, _middle, _first, _phone]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    await runAction(context, action, success: success);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pickPhoto(UserProfile me, ImageSource source) async {
    final messenger = ScaffoldMessenger.of(context);
    final picked = await ImagePicker().pickImage(
        source: source, preferredCameraDevice: CameraDevice.front, maxWidth: 480, maxHeight: 480, imageQuality: 75);
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    if (bytes.length > maxSmallPhotoBytes) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Photo trop lourde. Choisissez-en une autre.'), backgroundColor: AppColors.danger));
      return;
    }
    if (mounted) await _run(() => ref.read(repositoryProvider).saveUserPhoto(me.id, bytes), 'Photo enregistrée.');
  }

  Future<void> _setCode() async {
    if (!await confirmPassword(context, ref) || !mounted) return;
    final code = await showDialog<String>(context: context, builder: (_) => const _PunchCodeDialog());
    if (code != null && mounted) {
      await _run(() => ref.read(repositoryProvider).setPunchCode(code), 'Code personnel enregistré.');
    }
  }

  Future<void> _linkPhone(UserProfile me) async {
    if (!await confirmPassword(context, ref) || !mounted) return;
    final device = ref.read(punchDeviceProvider);
    if (!await device.fingerprint('Posez le doigt pour lier ce téléphone à votre compte') || !mounted) return;
    await _run(() async {
      final key = await ref.read(repositoryProvider).linkPhone(await device.installId());
      await device.savePhoneKey(me.id, key);
      ref.invalidate(phoneReadyProvider);
    }, 'Téléphone lié : vous pouvez pointer avec votre empreinte.');
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final names = ref.watch(shopNamesProvider);
    final device = ref.watch(punchDeviceProvider);
    final phoneReady = ref.watch(phoneReadyProvider).valueOrNull ?? false;
    final canPunch = me.isStaff || ref.watch(isDemoProvider);

    return Scaffold(
      appBar: appBar('Mon profil', subtitle: '${roleLabel(me.role)} · ${names[me.shopId] ?? ''}'),
      body: Form(
        key: _form,
        child: PageBody(maxWidth: 560, children: [
          if (!me.profileDone)
            const InfoNote(text: 'Bienvenue ! Vérifiez vos informations, puis choisissez comment pointer vos présences.'),
          Center(child: UserAvatar(uid: me.id, name: me.name, radius: 48)),
          Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
            TextButton.icon(
              onPressed: _busy ? null : () => _pickPhoto(me, ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text('Prendre une photo'),
            ),
            TextButton.icon(
              onPressed: _busy ? null : () => _pickPhoto(me, ImageSource.gallery),
              icon: const Icon(Icons.image_outlined),
              label: const Text('Choisir une photo'),
            ),
          ]),
          TextFormField(
            controller: _last,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Nom'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatoire' : null,
          ),
          TextFormField(
            controller: _middle,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Postnom'),
          ),
          TextFormField(
            controller: _first,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Prénom'),
            validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatoire' : null,
          ),
          TextFormField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Téléphone'),
          ),
          FilledButton(
            onPressed: _busy
                ? null
                : () {
                    if (!_form.currentState!.validate()) return;
                    _run(
                        () => ref.read(repositoryProvider).updateMyProfile(
                            lastName: _last.text, middleName: _middle.text, firstName: _first.text, phone: _phone.text),
                        'Profil enregistré.');
                  },
            child: const Text('Enregistrer mon profil'),
          ),
          if (canPunch) ...[
            const SectionTitle('Pointer mes présences'),
            Card(
              child: Column(children: [
                if (browserPunchAvailable) ...[
                  const ListTile(
                    leading: Icon(Icons.how_to_reg_outlined, color: AppColors.navy),
                    title: Text('Sur ce téléphone ou cet ordinateur', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('Rien à préparer : Présence › « Pointer mon arrivée », puis « Confirmer ». '
                        'Pas de code à taper.'),
                  ),
                  const Divider(),
                ],
                ListTile(
                  leading: const Icon(Icons.fingerprint, color: AppColors.navy),
                  title: const Text('Avec mon téléphone', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(phoneReady
                      ? 'Ce téléphone est lié à votre compte.'
                      : me.phoneLinked
                          ? 'Un autre appareil est lié. S’il est perdu, demandez au propriétaire de le retirer.'
                          : device.supportsPhonePunch
                              ? 'QR de la tablette, puis votre empreinte.'
                              : 'Installez l’application Android sur votre téléphone pour utiliser l’empreinte.'),
                  trailing: phoneReady
                      ? const Icon(Icons.check_circle, color: AppColors.success)
                      : device.supportsPhonePunch
                          ? TextButton(
                              onPressed: _busy
                                  ? null
                                  : () async {
                                      if (await device.hasFingerprint()) {
                                        await _linkPhone(me);
                                      } else if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                            content: Text('Aucune empreinte sur ce téléphone. Ajoutez la vôtre dans les '
                                                'réglages Android, ou pointez sur la tablette avec votre code.')));
                                      }
                                    },
                              child: const Text('Lier'),
                            )
                          : null,
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.pin_outlined, color: AppColors.navy),
                  title: const Text('Sur la tablette', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(me.hasPunchCode ? 'Code personnel choisi. La tablette prend votre photo.' : 'Choisissez un code à 4 chiffres.'),
                  trailing: TextButton(
                      onPressed: _busy ? null : _setCode, child: Text(me.hasPunchCode ? 'Changer' : 'Choisir')),
                ),
              ]),
            ),
            const InfoNote(
              text: 'Votre position et votre photo sont enregistrées au moment du pointage seulement. '
                  'Les photos de pointage sont supprimées après 60 jours. Votre empreinte ne quitte jamais votre téléphone.',
            ),
          ],
        ]),
      ),
    );
  }
}

class _PunchCodeDialog extends StatefulWidget {
  const _PunchCodeDialog();

  @override
  State<_PunchCodeDialog> createState() => _PunchCodeDialogState();
}

class _PunchCodeDialogState extends State<_PunchCodeDialog> {
  final _code = TextEditingController();
  final _again = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    _again.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _code.text;
    final error = code.length != 4
        ? '4 chiffres'
        : code == '1234' || code.split('').toSet().length == 1
            ? 'Trop facile à deviner'
            : code != _again.text
                ? 'Les deux codes sont différents'
                : null;
    error == null ? Navigator.pop(context, code) : setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) {
    Widget field(TextEditingController c, String label, {String? error}) => TextField(
          controller: c,
          obscureText: true,
          maxLength: 4,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: label, counterText: '', errorText: error),
          onSubmitted: (_) => _submit(),
        );
    return AlertDialog(
      title: const Text('Code personnel'),
      content: SizedBox(
        width: 320,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Ne le donnez à personne : il sert à pointer en votre nom.'),
          const SizedBox(height: 16),
          field(_code, 'Code à 4 chiffres'),
          const SizedBox(height: 12),
          field(_again, 'Répétez le code', error: _error),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        TextButton(onPressed: _submit, child: const Text('Enregistrer')),
      ],
    );
  }
}
