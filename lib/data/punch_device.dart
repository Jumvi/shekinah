import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:local_auth/local_auth.dart';

import '../core/locate.dart';
import '../models/models.dart';

export '../core/locate.dart' show LocationIssue;

/// Tablette enregistrée par le propriétaire : sa clé signe les QR et les pointages.
typedef TabletRegistration = ({String tabletId, String secret, String shopId});

/// Ce que l'appareil fournit pour pointer. Les clés restent dans son coffre sécurisé.
class PunchDevice implements PositionSource {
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

  /// Demande d'accès en cours : une seule à la fois, sinon Android peut ne jamais répondre à l'une d'elles.
  static Future<LocationIssue?>? _pendingAccess;

  /// Accès à la position, demandé si besoin ; null s'il est permis.
  @override
  Future<LocationIssue?> access() => _pendingAccess ??= _askAccess().whenComplete(() => _pendingAccess = null);

  Future<LocationIssue?> _askAccess() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return LocationIssue.serviceOff;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.deniedForever) return LocationIssue.blocked;
      if (permission == LocationPermission.denied) return LocationIssue.denied;
      return null;
    } catch (_) {
      return LocationIssue.denied;
    }
  }

  /// Ancien nom de [access].
  Future<LocationIssue?> locationAccess() => access();

  static PunchPosition _toPunch(Position p) =>
      PunchPosition(lat: p.latitude, lng: p.longitude, accuracy: p.accuracy, mocked: p.isMocked);

  static LocationSettings _settings(LocationAccuracy accuracy, {Duration? timeLimit}) =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? AndroidSettings(accuracy: accuracy, intervalDuration: const Duration(seconds: 1), timeLimit: timeLimit)
          : LocationSettings(accuracy: accuracy, timeLimit: timeLimit);

  @override
  Future<({PunchPosition position, DateTime at})?> lastKnown() async {
    if (kIsWeb) return null; // non disponible dans un navigateur
    final p = await Geolocator.getLastKnownPosition();
    return p == null ? null : (position: _toPunch(p), at: p.timestamp);
  }

  /// Positions successives, de plus en plus précises tant que le GPS s'affine.
  @override
  Stream<PunchPosition> fixes() => Geolocator.getPositionStream(locationSettings: _settings(LocationAccuracy.best))
      .map(_toPunch);

  /// Ancien nom de [fixes].
  Stream<PunchPosition> watchPosition() => fixes();

  /// Position approximative (réseau, wifi), quand le GPS ne répond pas.
  @override
  Future<PunchPosition?> rough() async {
    try {
      return _toPunch(await Geolocator.getCurrentPosition(
          locationSettings: _settings(LocationAccuracy.medium, timeLimit: const Duration(seconds: 15))));
    } catch (_) {
      return null;
    }
  }

  /// Ancien nom de [rough].
  Future<PunchPosition?> roughPosition() => rough();

  /// Recherche complète pour un pointage : revient toujours, en ~20 s au plus une fois l'accès donné.
  Future<LocateResult> locate({void Function(PunchPosition)? onProgress}) =>
      locatePosition(this, onProgress: onProgress);

  /// Position actuelle, ou null (GPS éteint, refusé ou trop lent) : le pointage est alors signalé.
  Future<PunchPosition?> position() async => (await locate()).position;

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
  static const _shop = PunchPosition(lat: -10.7167, lng: 25.4667, accuracy: 8);
  @override
  Future<LocationIssue?> access() async => null;
  @override
  Future<({PunchPosition position, DateTime at})?> lastKnown() async => (position: _shop, at: DateTime.now());
  @override
  Stream<PunchPosition> fixes() => Stream.value(_shop);
  @override
  Future<PunchPosition?> rough() async => _shop;
}
