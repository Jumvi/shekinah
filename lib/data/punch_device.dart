import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:local_auth/local_auth.dart';

import '../models/models.dart';

/// Tablette enregistrée par le propriétaire : sa clé signe les QR et les pointages.
typedef TabletRegistration = ({String tabletId, String secret, String shopId});

/// Pourquoi la position n'est pas disponible.
enum LocationIssue {
  /// Localisation de l'appareil éteinte.
  serviceOff,

  /// Refusée cette fois-ci : on peut redemander (application installée).
  denied,

  /// Refusée pour de bon : à rétablir dans les réglages du navigateur, du système ou du téléphone.
  blocked,

  /// Site ouvert sans https : le navigateur interdit la position.
  insecure,

  /// L'appareil n'arrive pas à se situer (pas de GPS, wifi ni réseau utilisable).
  unavailable,

  /// Pas de réponse à temps.
  timeout,

  /// Autre erreur : le détail technique est gardé pour la diagnostiquer.
  failed,
}

/// Raison précise d'un échec de position, avec le message technique quand il y en a un.
typedef LocationProblem = ({LocationIssue issue, String? detail});

/// Traduit une erreur de position en raison, au lieu de tout appeler « refusé ».
LocationProblem locationProblemOf(Object error) {
  String? text(String? m) => m == null || m.trim().isEmpty ? null : m.trim();
  return switch (error) {
    // Sur le web, un refus vient du site, du navigateur ou du système (Mac, Android, iPhone).
    PermissionDeniedException() => (issue: kIsWeb ? LocationIssue.blocked : LocationIssue.denied, detail: text(error.message)),
    LocationServiceDisabledException() => (issue: LocationIssue.serviceOff, detail: null),
    TimeoutException() => (issue: LocationIssue.timeout, detail: text(error.message)),
    PositionUpdateException() => (issue: LocationIssue.unavailable, detail: text(error.message)),
    _ => (issue: LocationIssue.failed, detail: text('$error')),
  };
}

/// Raison précise, avec où régler, et le détail technique s'il y en a un.
String locationProblemText(LocationProblem p) {
  const browserTip = 'Si le site est déjà autorisé, c’est l’appareil qui bloque le navigateur : '
      'Mac › Réglages Système › Confidentialité et sécurité › Service de localisation › activez-le, et votre navigateur ; '
      'Windows › Paramètres › Confidentialité › Localisation ; '
      'Android › Paramètres › Applications › Chrome › Autorisations › Position › Autoriser ; '
      'iPhone › Réglages › Confidentialité › Service de localisation › Sites Safari › « Lorsque l’app est active ».';
  const fallback = 'Pour placer une boutique, vous pouvez aussi toucher la carte ou « Coller des coordonnées ».';
  final text = switch (p.issue) {
    LocationIssue.serviceOff =>
      'La localisation de l’appareil est éteinte. Activez-la (« Position » dans les réglages rapides), puis réessayez.',
    LocationIssue.denied => 'L’accès à la position n’a pas été accordé. Réessayez et choisissez « Autoriser ».',
    LocationIssue.blocked => kIsWeb
        ? 'Le navigateur n’a pas donné la position. Touchez le cadenas (ou ⓘ) à gauche de l’adresse du site, '
            'mettez « Position » sur « Autoriser », rechargez la page, puis réessayez. $browserTip'
        : 'La position est bloquée pour l’application. Ouvrez Réglages › Applications › La Shekinah GFS › '
            'Autorisations › Position › « Autoriser », puis réessayez.',
    LocationIssue.insecure => 'Ce site est ouvert sans « https » : le navigateur interdit alors la position. '
        'Ouvrez l’adresse officielle qui commence par https://.',
    LocationIssue.unavailable => 'L’appareil n’arrive pas à se situer (ni GPS, ni wifi, ni réseau). '
        'Activez la localisation et le wifi, approchez-vous d’une fenêtre, puis réessayez. $fallback',
    LocationIssue.timeout => 'La position n’est pas arrivée à temps. Approchez-vous d’une fenêtre ou sortez, puis réessayez. '
        '$fallback',
    LocationIssue.failed => 'La position n’a pas pu être obtenue. $fallback',
  };
  return p.detail == null ? text : '$text\n(Détail technique : ${p.detail})';
}

/// La position n'est permise qu'en https (ou sur l'ordinateur de développement).
bool get _insecureWeb =>
    kIsWeb && Uri.base.scheme != 'https' && !const {'localhost', '127.0.0.1'}.contains(Uri.base.host);

/// Ce que l'appareil fournit pour pointer. Les clés restent dans son coffre sécurisé.
class PunchDevice {
  static const _storage = FlutterSecureStorage();

  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null; // Coffre illisible (sauvegarde restaurée sur un autre appareil) : à lier de nouveau.
    }
  }

  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
  Future<void> delete(String key) => _storage.delete(key: key);

  /// L'empreinte n'existe que dans l'application installée, pas dans le navigateur.
  bool get supportsPhonePunch => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> hasFingerprint() async {
    if (!supportsPhonePunch) return false;
    try {
      return (await LocalAuthentication().getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Demande le doigt du propriétaire du téléphone. Faux s'il est refusé ou annulé.
  Future<bool> fingerprint(String reason) async {
    try {
      return await LocalAuthentication().authenticate(localizedReason: reason, biometricOnly: true);
    } catch (_) {
      return false;
    }
  }

  /// Accès à la position, demandé si besoin ; null s'il est permis (ou s'il sera demandé par le navigateur).
  Future<LocationProblem?> locationAccess() async {
    if (_insecureWeb) return (issue: LocationIssue.insecure, detail: Uri.base.origin);
    if (kIsWeb) {
      // Le navigateur pose lui-même la question « Autoriser » à la première mesure.
      // On ne s'arrête ici que s'il dit déjà « bloqué » ; sinon la mesure dira la vraie raison.
      try {
        if (await Geolocator.checkPermission() == LocationPermission.deniedForever) {
          return (issue: LocationIssue.blocked, detail: null);
        }
      } catch (_) {
        // Navigateur sans API Permissions : la mesure posera la question.
      }
      return null;
    }
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return (issue: LocationIssue.serviceOff, detail: null);
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.deniedForever) return (issue: LocationIssue.blocked, detail: null);
      if (permission == LocationPermission.denied) return (issue: LocationIssue.denied, detail: null);
      return null;
    } catch (e) {
      return locationProblemOf(e);
    }
  }

  /// Positions successives, de plus en plus précises tant que le GPS s'affine.
  /// Une erreur arrive dans le flux : la traduire avec [locationProblemOf].
  Stream<PunchPosition> watchPosition() => Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.best),
      ).map((p) => PunchPosition(lat: p.latitude, lng: p.longitude, accuracy: p.accuracy, mocked: p.isMocked));

  /// Position approximative (réseau, wifi), quand le GPS ne répond pas ; sinon la raison de l'échec.
  Future<({PunchPosition? position, LocationProblem? problem})> roughPosition() async {
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 15)),
      );
      return (
        position: PunchPosition(lat: p.latitude, lng: p.longitude, accuracy: p.accuracy, mocked: p.isMocked),
        problem: null,
      );
    } catch (e) {
      return (position: null, problem: locationProblemOf(e));
    }
  }

  /// Position actuelle, ou null (GPS éteint, refusé ou trop lent) : le pointage est alors signalé.
  Future<PunchPosition?> position({Duration timeout = const Duration(seconds: 12)}) async {
    try {
      if (_insecureWeb) return null;
      // Sur le web, c'est la mesure elle-même qui fait apparaître « Autoriser ».
      if (!kIsWeb) {
        if (!await Geolocator.isLocationServiceEnabled()) return null;
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return null;
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(accuracy: LocationAccuracy.high, timeLimit: timeout),
      );
      return PunchPosition(lat: p.latitude, lng: p.longitude, accuracy: p.accuracy, mocked: p.isMocked);
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- téléphone

  /// Identifiant de cette installation, créé une seule fois.
  Future<String> installId() async {
    final existing = await read('installId');
    if (existing != null) return existing;
    final random = Random.secure();
    final id = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    await write('installId', id);
    return id;
  }

  Future<String?> phoneKey(String uid) => read('phoneKey_$uid');
  Future<void> savePhoneKey(String uid, String key) => write('phoneKey_$uid', key);

  // ---------------------------------------------------------------- tablette

  Future<TabletRegistration?> tablet() async {
    final raw = await read('tablet');
    if (raw == null) return null;
    final m = jsonDecode(raw) as Map<String, dynamic>;
    return (tabletId: m['tabletId'] as String, secret: m['secret'] as String, shopId: m['shopId'] as String);
  }

  Future<void> saveTablet(TabletRegistration t) async {
    await delete('team');
    await write('tablet', jsonEncode({'tabletId': t.tabletId, 'secret': t.secret, 'shopId': t.shopId}));
  }

  Future<void> forgetTablet() async {
    await delete('tablet');
    await delete('team');
  }

  /// Dernière équipe connue, pour pointer sans internet.
  Future<List<TeamMember>> cachedTeam() async {
    final raw = await read('team');
    if (raw == null) return const [];
    return [for (final m in jsonDecode(raw) as List) TeamMember.fromMap(m as Map<String, dynamic>)];
  }

  Future<void> cacheTeam(List<TeamMember> team) => write('team', jsonEncode([for (final m in team) m.toMap()]));
}

/// Mode test : tout est en mémoire, la position est celle de la boutique et l'empreinte réussit.
class DemoPunchDevice extends PunchDevice {
  DemoPunchDevice(Map<String, String> initial) : _values = {...initial};

  final Map<String, String> _values;

  @override
  Future<String?> read(String key) async => _values[key];
  @override
  Future<void> write(String key, String value) async => _values[key] = value;
  @override
  Future<void> delete(String key) async => _values.remove(key);
  @override
  bool get supportsPhonePunch => true;
  @override
  Future<bool> hasFingerprint() async => true;
  @override
  Future<bool> fingerprint(String reason) async => true;
  @override
  Future<PunchPosition?> position({Duration timeout = Duration.zero}) async =>
      const PunchPosition(lat: -10.7167, lng: 25.4667, accuracy: 8);
  @override
  Future<LocationProblem?> locationAccess() async => null;
  @override
  Stream<PunchPosition> watchPosition() => Stream.value(const PunchPosition(lat: -10.7167, lng: 25.4667, accuracy: 8));
  @override
  Future<({PunchPosition? position, LocationProblem? problem})> roughPosition() async =>
      (position: await position(), problem: null);
}
