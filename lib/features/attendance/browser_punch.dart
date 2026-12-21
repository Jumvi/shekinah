import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/attendance.dart';
import '../../core/config.dart';
import '../../core/widgets.dart';
import '../../data/providers.dart';
import '../../data/punch_device.dart';
import '../../models/models.dart';
import 'punch.dart';

/// Lance la recherche de position avant le clic, pour qu'elle soit prête au moment de pointer.
/// Après un échec ou un refus, on ne redemande qu'à l'ouverture du pointage.
void warmUpPunchPosition(WidgetRef ref) {
  final tracker = ref.read(punchDeviceProvider).tracker;
  if (tracker.state.value.problem == null) unawaited(tracker.start());
}

/// Pointer depuis son propre appareil en une touche : « Confirmer » envoie l'heure du clic,
/// avec la position et la photo si elles sont prêtes.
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
      await _tracker.accessAnswered;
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
    } finally {
      if (!_cameraDone.isCompleted) _cameraDone.complete();
    }
  }

  /// Photo facultative : jointe si la caméra répond vite, sinon le pointage part sans elle.
  Future<Uint8List?> _takePhoto() async {
    Future<Uint8List?> take() async {
      try {
        await _cameraDone.future;
        final bytes = await (await _camera?.takePicture())?.readAsBytes();
        return bytes == null || bytes.length > maxSmallPhotoBytes ? null : bytes;
      } catch (_) {
        return null;
      }
    }

    return take().timeout(const Duration(seconds: 2), onTimeout: () => null);
  }

  Future<void> _confirm(UserProfile me) async {
    if (_busy) return;
    // L'heure retenue est celle du clic, pas celle où la position et la photo sont prêtes.
    final at = DateTime.now();
    setState(() => _busy = true);
    final (photo, position) = await (_demo ? Future<Uint8List?>.value() : _takePhoto(), _tracker.best()).wait;
    if (!mounted) return;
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

    // Le bouton retour ne doit pas interrompre un envoi en cours.
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text('Pointer mon ${widget.type.label.toLowerCase()}'),
        scrollable: true,
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (camera != null) ...[
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(height: 200, child: CameraPreview(camera)),
                ),
              ),
              const SizedBox(height: 10),
            ],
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
      ),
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
    final flags = p == null ? const <String>[] : ownDevicePunchFlags(shop, p);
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
