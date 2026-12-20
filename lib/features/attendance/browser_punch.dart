import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/config.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../data/punch_device.dart';
import '../../models/models.dart';
import 'punch.dart';

/// Précision GPS maximale pour pointer depuis le navigateur, en mètres (MAX_BROWSER_ACCURACY dans functions/src/attendance.ts).
const maxBrowserAccuracy = 150.0;

/// Le pointage depuis le navigateur n'existe que sur le site ; vrai aussi dans les tests.
@visibleForTesting
bool forceBrowserPunch = false;

bool get browserPunchAvailable => kIsWeb || forceBrowserPunch;

/// Pointer depuis le navigateur du téléphone : position précise, photo prise à l'instant et code personnel.
/// Le serveur refait tous les contrôles (functions/src/index.ts, onPunchCreated).
Future<void> showBrowserPunch(BuildContext context, PunchType type) =>
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => BrowserPunchDialog(type: type));

class BrowserPunchDialog extends ConsumerStatefulWidget {
  const BrowserPunchDialog({super.key, required this.type});

  final PunchType type;

  @override
  ConsumerState<BrowserPunchDialog> createState() => _BrowserPunchDialogState();
}

class _BrowserPunchDialogState extends ConsumerState<BrowserPunchDialog> {
  final _code = TextEditingController();
  StreamSubscription<PunchPosition>? _watch;
  PunchPosition? _position;
  LocationProblem? _problem;
  bool _locating = true;
  CameraController? _camera;
  bool _cameraFailed = false;
  bool _busy = false;
  String? _error;
  ({PunchResult result, DateTime at})? _done;

  bool get _demo => ref.read(isDemoProvider);

  @override
  void initState() {
    super.initState();
    _locate();
    if (!_demo) _openCamera();
  }

  @override
  void dispose() {
    _watch?.cancel();
    _camera?.dispose();
    _code.dispose();
    super.dispose();
  }

  /// La position s'affine tant que le dialogue est ouvert ; on garde la plus précise.
  Future<void> _locate() async {
    final device = ref.read(punchDeviceProvider);
    final problem = await device.locationAccess();
    if (!mounted) return;
    if (problem != null) {
      return setState(() {
        _problem = problem;
        _locating = false;
      });
    }
    _watch = device.watchPosition().listen(
      (p) {
        if (!mounted) return;
        final best = _position;
        if (best == null || p.accuracy <= best.accuracy) {
          setState(() {
            _position = p;
            _problem = null;
          });
        }
      },
      onError: (Object e) {
        if (mounted && _position == null) {
          setState(() {
            _problem = locationProblemOf(e);
            _locating = false;
          });
        }
      },
    );
  }

  Future<void> _openCamera() async {
    CameraController? c;
    try {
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

  Future<Uint8List?> _takePhoto() async {
    try {
      final bytes = await (await _camera?.takePicture())?.readAsBytes();
      return bytes == null || bytes.length > maxSmallPhotoBytes ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> _submit(UserProfile me) async {
    final position = _position;
    if (_busy || position == null || _code.text.length != 4) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final photo = _demo ? null : await _takePhoto();
    if (!_demo && photo == null) {
      return setState(() {
        _busy = false;
        _error = 'La photo n’a pas pu être prise : autorisez la caméra, puis réessayez.';
      });
    }
    final at = DateTime.now();
    final result = await submitPunch(
      ref,
      Punch(
        uid: me.id,
        shopId: me.shopId ?? '',
        type: widget.type,
        at: at,
        position: position,
        code: _code.text,
        signature: '',
        browser: true,
      ),
      photo: photo,
    );
    if (!mounted) return;
    unawaited(_watch?.cancel());
    setState(() {
      _busy = false;
      _done = (result: result, at: at);
    });
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    final done = _done;
    if (done != null) {
      return AlertDialog(
        content: PunchResultView(result: done.result, type: widget.type, at: done.at, name: me.name),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fermer'))],
      );
    }
    if (!me.hasPunchCode) {
      return AlertDialog(
        title: const Text('Code personnel à choisir'),
        content: const Text('Pour pointer, choisissez d’abord votre code à 4 chiffres dans « Mon profil ».'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fermer'))],
      );
    }

    final shop = (ref.watch(shopsProvider).valueOrNull ?? const <Shop>[]).where((s) => s.id == me.shopId).firstOrNull;
    final position = _position;
    final precise = position != null && position.accuracy <= maxBrowserAccuracy;
    final far = precise ? positionRefusal(shop, position) : null;
    final camera = _camera;
    final photoReady = _demo || camera != null;
    final canSend = !_busy && precise && far == null && photoReady && _code.text.length == 4 && shop?.hasLocation == true;

    final (Tone tone, String text) = switch (null) {
      _ when shop != null && !shop.hasLocation => (
          Tone.danger,
          'La boutique n’est pas encore placée sur la carte : le propriétaire doit la placer (Boutiques › Adresse et emplacement).'
        ),
      _ when _problem != null => (Tone.danger, locationProblemText(_problem!)),
      _ when position == null => (Tone.info, 'Recherche de votre position… Restez dans la boutique, près d’une fenêtre si possible.'),
      _ when !precise => (
          Tone.warning,
          'Position à ${position.accuracy.round()} m près : trop imprécise (il faut ${maxBrowserAccuracy.round()} m au plus). '
              'Patientez, ou sortez devant la boutique.'
        ),
      _ when far != null => (Tone.danger, far),
      _ => (Tone.success, 'Position à ${position.accuracy.round()} m près : vous êtes dans la boutique.'),
    };

    return AlertDialog(
      title: Text('Pointer mon ${widget.type.label.toLowerCase()}'),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InfoNote(text: text, tone: tone),
          if (_locating && position == null && _problem == null) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          if (camera != null)
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(height: 150, child: CameraPreview(camera)),
              ),
            )
          else if (!_demo)
            InfoNote(
              text: _cameraFailed
                  ? 'Caméra indisponible : autorisez la caméra pour ce site (cadenas à gauche de l’adresse), puis rouvrez.'
                  : 'Ouverture de la caméra… Autorisez-la : votre photo est prise à la validation.',
              tone: _cameraFailed ? Tone.danger : Tone.info,
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _code,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 4,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Mon code personnel (4 chiffres)', counterText: ''),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => canSend ? _submit(me) : null,
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            InfoNote(text: _error!, tone: Tone.danger),
          ],
          const SizedBox(height: 8),
          const Text('Votre position et votre photo sont envoyées avec le pointage ; le responsable peut les vérifier.',
              style: TextStyle(color: AppColors.muted, fontSize: 12)),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: canSend ? () => _submit(me) : null,
          child: Text(_busy ? 'Envoi…' : 'Pointer'),
        ),
      ],
    );
  }
}
