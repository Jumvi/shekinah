import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/attendance.dart';
import '../../core/config.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../data/punch_device.dart';
import '../../models/models.dart';
import 'punch.dart';

/// Le pointage depuis son propre appareil (navigateur) n'existe que sur le site ; vrai aussi dans les tests.
@visibleForTesting
bool forceBrowserPunch = false;

bool get browserPunchAvailable => kIsWeb || forceBrowserPunch;

/// Lance la recherche de position avant le clic, pour qu'elle soit prête au moment de pointer.
void warmUpPunchPosition(WidgetRef ref) {
  if (browserPunchAvailable) unawaited(ref.read(punchDeviceProvider).tracker.start());
}

/// Pointer depuis son propre appareil en une touche : « Confirmer » prend la photo et envoie.
/// Rien ne bloque (sauf une position simulée) : ce qui manque est signalé au responsable
/// (functions/src/index.ts, onPunchCreated).
Future<void> showBrowserPunch(BuildContext context, PunchType type) =>
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => BrowserPunchDialog(type: type));

class BrowserPunchDialog extends ConsumerStatefulWidget {
  const BrowserPunchDialog({super.key, required this.type});

  final PunchType type;

  @override
  ConsumerState<BrowserPunchDialog> createState() => _BrowserPunchDialogState();
}

class _BrowserPunchDialogState extends ConsumerState<BrowserPunchDialog> {
  late final PositionTracker _tracker = ref.read(punchDeviceProvider).tracker;
  CameraController? _camera;
  final _cameraDone = Completer<void>();
  bool _busy = false;
  ({PunchResult result, DateTime at})? _done;

  bool get _demo => ref.read(isDemoProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_tracker.start());
    _demo ? _cameraDone.complete() : _openCamera();
  }

  @override
  void dispose() {
    _camera?.dispose();
    super.dispose();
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
    } finally {
      if (!_cameraDone.isCompleted) _cameraDone.complete();
      if (mounted) setState(() {});
    }
  }

  Future<Uint8List?> _takePhoto() async {
    // La caméra s'ouvre encore : on l'attend un peu, sinon le pointage part sans photo.
    await _cameraDone.future.timeout(const Duration(seconds: 5), onTimeout: () {});
    try {
      final bytes = await (await _camera?.takePicture())?.readAsBytes();
      return bytes == null || bytes.length > maxSmallPhotoBytes ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> _confirm(UserProfile me) async {
    if (_busy) return;
    setState(() => _busy = true);
    final photo = _demo ? null : await _takePhoto();
    final position = await _tracker.best();
    final at = DateTime.now();
    final result = await submitPunch(
      ref,
      Punch(
        uid: me.id,
        shopId: me.shopId ?? '',
        type: widget.type,
        at: at,
        position: position,
        signature: '',
        browser: true,
      ),
      photo: photo,
    );
    if (!mounted) return;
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

    final shop = (ref.watch(shopsProvider).valueOrNull ?? const <Shop>[]).where((s) => s.id == me.shopId).firstOrNull;
    final camera = _camera;
    final cameraFailed = !_demo && camera == null && _cameraDone.isCompleted;

    return AlertDialog(
      title: Text('Pointer mon ${widget.type.label.toLowerCase()}'),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (camera != null)
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(height: 200, child: CameraPreview(camera)),
              ),
            )
          else if (!_demo)
            SizedBox(
              height: 120,
              child: Center(
                child: cameraFailed
                    ? const Icon(Icons.no_photography_outlined, size: 48, color: AppColors.muted)
                    : const CircularProgressIndicator(),
              ),
            ),
          if (cameraFailed)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('Caméra indisponible : le pointage partira sans photo.',
                  textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: 12)),
            ),
          const SizedBox(height: 10),
          ValueListenableBuilder<PositionState>(
            valueListenable: _tracker.state,
            builder: (_, s, __) => _PositionLine(state: s, shop: shop),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton.icon(
          onPressed: _busy ? null : () => _confirm(me),
          icon: const Icon(Icons.check),
          label: Text(_busy ? 'Envoi…' : 'Confirmer'),
        ),
      ],
    );
  }
}

/// Une seule ligne simple sur la position : jamais bloquante.
class _PositionLine extends StatelessWidget {
  const _PositionLine({required this.state, required this.shop});

  final PositionState state;
  final Shop? shop;

  @override
  Widget build(BuildContext context) {
    final p = state.position;
    final flags = p == null ? const <String>[] : ownDevicePunchFlags(shop, p, hasPhoto: true);
    final (Tone tone, String text) = switch (p) {
      null when state.searching => (Tone.info, 'Recherche de votre position…'),
      null => (Tone.warning, 'Position non trouvée : le pointage est envoyé quand même, votre responsable vérifiera.'),
      _ when p.mocked => (Tone.danger, 'Position simulée : désactivez toute application de fausse localisation.'),
      _ when flags.contains('far') => (
          Tone.warning,
          'Vous semblez loin de la boutique : le pointage sera vérifié par votre responsable.'
        ),
      _ when flags.contains('imprecise') => (Tone.info, 'Position approximative : votre responsable vérifiera.'),
      _ => (Tone.success, 'Position trouvée.'),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InfoNote(text: text, tone: tone),
      if (state.searching && p == null) const LinearProgressIndicator(),
    ]);
  }
}
