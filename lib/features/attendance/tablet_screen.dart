import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/config.dart';
import '../../core/responsive.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../data/punch_device.dart';
import '../../models/models.dart';
import '../profile/profile_screen.dart';
import 'punch.dart';

/// Écran de la tablette : QR à scanner avec son téléphone, ou son nom, son code et une photo.
class TabletScreen extends ConsumerStatefulWidget {
  const TabletScreen({super.key});

  @override
  ConsumerState<TabletScreen> createState() => _TabletScreenState();
}

class _TabletScreenState extends ConsumerState<TabletScreen> {
  List<TeamMember> team = const [];
  String? teamError;
  bool loaded = false;

  @override
  void initState() {
    super.initState();
    _loadTeam();
  }

  /// L'équipe gardée sur la tablette d'abord, puis la liste à jour si le réseau répond.
  Future<void> _loadTeam() async {
    final device = ref.read(punchDeviceProvider);
    final tablet = await ref.read(thisTabletProvider.future);
    if (tablet == null) return;
    final cached = await device.cachedTeam();
    if (mounted) setState(() => team = cached);
    try {
      final fresh = await ref.read(repositoryProvider).tabletTeam(tablet.tabletId, tablet.secret);
      await device.cacheTeam(fresh);
      if (mounted) setState(() => team = fresh);
    } catch (e) {
      if (mounted) setState(() => teamError = 'Liste non mise à jour : ${errorText(e)}');
    }
    if (mounted) setState(() => loaded = true);
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final tablet = ref.watch(thisTabletProvider);
    final names = ref.watch(shopNamesProvider);
    return Scaffold(
      appBar: appBar('Pointage', subtitle: names[me.shopId]),
      body: AsyncView(
        value: tablet,
        builder: (t) {
          if (t == null || t.shopId != me.shopId) {
            return const EmptyState('Cet appareil n’est pas enregistré comme tablette de cette boutique.\n'
                'Le propriétaire l’enregistre dans Présences › Horaires et emplacements.');
          }
          final qr = AppCard(
            padding: const EdgeInsets.all(20),
            child: Column(children: [
              const Text('Avec mon téléphone', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const Text('Application à jour : pointez directement dans « Ma présence ».\n'
                  'Ancienne version : scannez ce code.',
                  textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 12),
              _RotatingQr(t),
            ]),
          );
          final list = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Sans téléphone : touchez votre nom', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            if (teamError != null) ...[InfoNote(text: teamError!, tone: Tone.warning), const SizedBox(height: 12)],
            if (team.isEmpty)
              loaded ? const EmptyState('Aucun employé dans cette boutique.') : const Center(child: CircularProgressIndicator())
            else
              AdaptiveGrid(minItemWidth: 150, maxColumns: 3, children: [
                for (final m in team)
                  AppCard(
                    onTap: () => showDialog<void>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => _PunchDialog(member: m, tablet: t),
                    ),
                    child: Column(children: [
                      UserAvatar(uid: m.uid, name: m.name, radius: 26),
                      const SizedBox(height: 8),
                      Text(m.name,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ]),
                  ),
              ]),
          ]);
          return PageBody(children: [
            if (context.isPhone) ...[qr, list]
            else
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 320, child: qr),
                const SizedBox(width: 24),
                Expanded(child: list),
              ]),
          ]);
        },
      ),
    );
  }
}

class _RotatingQr extends StatefulWidget {
  const _RotatingQr(this.tablet);
  final TabletRegistration tablet;

  @override
  State<_RotatingQr> createState() => _RotatingQrState();
}

class _RotatingQrState extends State<_RotatingQr> {
  late final Timer _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final left = qrStepSeconds - (now.millisecondsSinceEpoch ~/ 1000) % qrStepSeconds;
    return Column(children: [
      QrImageView(
        data: tabletQr(widget.tablet.tabletId, widget.tablet.secret, now),
        size: 240,
        semanticsLabel: 'QR de pointage',
      ),
      const SizedBox(height: 8),
      SizedBox(width: 240, child: LinearProgressIndicator(value: left / qrStepSeconds, color: AppColors.accent)),
      const SizedBox(height: 8),
      Text(shopTime(now), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
    ]);
  }
}

/// Arrivée ou départ, code personnel, photo prise à la validation.
class _PunchDialog extends ConsumerStatefulWidget {
  const _PunchDialog({required this.member, required this.tablet});

  final TeamMember member;
  final TabletRegistration tablet;

  @override
  ConsumerState<_PunchDialog> createState() => _PunchDialogState();
}

class _PunchDialogState extends ConsumerState<_PunchDialog> {
  final _code = TextEditingController();
  late final Future<PunchPosition?> _position = _findPosition();
  bool _locating = true;
  PunchPosition? _found;
  CameraController? _camera;
  bool _cameraFailed = false;
  bool _busy = false;
  PunchType? _type;
  ({PunchResult result, DateTime at})? _done;
  Timer? _autoClose;

  @override
  void initState() {
    super.initState();
    _position; // Le GPS cherche pendant la saisie du code.
    if (widget.member.hasPunchCode && !ref.read(isDemoProvider)) _openCamera();
  }

  Future<PunchPosition?> _findPosition() async {
    final result = await ref.read(punchDeviceProvider).locate(onProgress: (p) {
      if (mounted) setState(() => _found = p);
    });
    if (mounted) {
      setState(() {
        _locating = false;
        _found = result.position;
      });
    }
    return result.position;
  }

  Future<void> _openCamera() async {
    CameraController? c;
    try {
      // Une seule demande d'autorisation à la fois : la position d'abord, la caméra ensuite.
      await ref.read(punchDeviceProvider).access().timeout(const Duration(seconds: 30), onTimeout: () => null);
      if (!mounted) return;
      final cameras = await availableCameras();
      final front = cameras.where((x) => x.lensDirection == CameraLensDirection.front).firstOrNull ?? cameras.first;
      c = CameraController(front, ResolutionPreset.low, enableAudio: false);
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() => _camera = c);
    } catch (_) {
      await c?.dispose();
      if (mounted) setState(() => _cameraFailed = true);
    }
  }

  @override
  void dispose() {
    _autoClose?.cancel();
    _camera?.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<Uint8List?> _takePhoto() async {
    try {
      final bytes = await (await _camera?.takePicture())?.readAsBytes();
      return bytes == null || bytes.length > maxSmallPhotoBytes ? null : bytes;
    } catch (_) {
      return null; // Le pointage est accepté, et signalé « sans photo ».
    }
  }

  Future<void> _submit() async {
    final type = _type;
    if (_busy || type == null || _code.text.length != 4) return;
    setState(() => _busy = true);
    final at = DateTime.now();
    final photo = await _takePhoto();
    final t = widget.tablet;
    final result = await submitPunch(
      ref,
      Punch(
        uid: widget.member.uid,
        shopId: t.shopId,
        type: type,
        at: at,
        // La recherche revient toujours d'elle-même ; cette limite n'est qu'une sécurité.
        position: await _position.timeout(const Duration(seconds: 25), onTimeout: () => null),
        tabletId: t.tabletId,
        code: _code.text,
        signature: signPunch(t.secret, uid: widget.member.uid, type: type, at: at, proof: t.tabletId),
      ),
      photo: photo,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _done = (result: result, at: at);
    });
    _autoClose = Timer(const Duration(seconds: 6), () {
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.member;
    final done = _done;
    final camera = _camera;
    if (!m.hasPunchCode || done != null) {
      return AlertDialog(
        content: done != null
            ? PunchResultView(result: done.result, type: _type!, at: done.at, name: m.name)
            : Text('${m.name} n’a pas encore choisi de code personnel. Il se choisit dans « Mon profil », avec son propre compte.'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fermer'))],
      );
    }
    return AlertDialog(
      title: Text(m.name),
      scrollable: true,
      content: SizedBox(
        width: 340,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (camera != null)
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(height: 150, child: CameraPreview(camera)),
              ),
            )
          else
            InfoNote(
              text: _cameraFailed
                  ? 'Caméra indisponible : le pointage sera signalé « sans photo ».'
                  : 'Votre photo est prise à la validation.',
              tone: _cameraFailed ? Tone.warning : Tone.info,
            ),
          const SizedBox(height: 8),
          _PositionStatus(locating: _locating, found: _found),
          const SizedBox(height: 16),
          ChoiceRow<PunchType>(
            options: PunchType.values,
            selected: _type,
            label: (t) => t.label,
            onSelected: (t) => setState(() => _type = t),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _code,
            obscureText: true,
            maxLength: 4,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(fontSize: 22, letterSpacing: 8),
            decoration: InputDecoration(
              labelText: 'Code personnel',
              counterText: '',
              helperText: ref.watch(isDemoProvider) ? 'Mode test : 4821, ou celui choisi dans « Mon profil »' : null,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Annuler')),
        TextButton(
          onPressed: _busy || _type == null || _code.text.length != 4 ? null : _submit,
          child: Text(_busy ? 'Envoi…' : 'Valider'),
        ),
      ],
    );
  }
}

/// Où en est la position, sous la photo.
class _PositionStatus extends StatelessWidget {
  const _PositionStatus({required this.locating, required this.found});

  final bool locating;
  final PunchPosition? found;

  @override
  Widget build(BuildContext context) {
    final p = found;
    final (icon, color, text) = p != null
        ? (Icons.location_on, AppColors.success, 'Position trouvée (± ${p.accuracy.round()} m)')
        : locating
            ? (Icons.location_searching, AppColors.muted, 'Recherche de la position…')
            : (Icons.location_off, AppColors.danger, 'Position introuvable : le pointage sera signalé « sans GPS ».');
    return Row(children: [
      Icon(icon, size: 16, color: color),
      const SizedBox(width: 6),
      Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: color))),
    ]);
  }
}
