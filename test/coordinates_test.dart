import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/core/geocode.dart';
import 'package:gestion_boutiques/features/seller/cash_gate.dart';
import 'package:gestion_boutiques/models/models.dart';

void main() {
  group('coordonnées collées', () {
    test('copiées de Google Maps', () {
      final p = parseCoordinates('-10.716700, 25.466700')!;
      expect((p.lat, p.lng), (-10.7167, 25.4667));
      expect(parseCoordinates(' -4.3217 15.3125 ')?.lng, 15.3125);
    });

    test('dans un lien', () {
      expect(parseCoordinates('https://www.google.com/maps/@-10.7167,25.4667,17z')?.lat, -10.7167);
      expect(parseCoordinates('https://maps.google.com/?q=-10.7167,25.4667')?.lng, 25.4667);
      expect(parseCoordinates('https://www.google.com/maps/place/X/data=!3d-10.7167!4d25.4667')?.lat, -10.7167);
      expect(parseCoordinates('https://maps.google.com/?q=-10.7167%2C25.4667')?.lng, 25.4667);
    });

    test('refusées si illisibles ou hors du globe', () {
      expect(parseCoordinates(''), isNull);
      expect(parseCoordinates('Kolwezi'), isNull);
      expect(parseCoordinates('95, 25'), isNull);
      expect(parseCoordinates('%E0%A4%A'), isNull);
    });
  });

  group('demande de réouverture de caisse', () {
    AppRequest request(String id, String sessionId, {String type = 'cash_reopen', String status = 'pending'}) => AppRequest(
          id: id,
          type: type,
          status: status,
          shopId: 's1',
          createdByName: 'V',
          summary: '',
          payload: {'sessionId': sessionId},
          createdAt: DateTime(2026, 12, 20, 10),
        );
    const till = CashSession(id: 'v_2026-12-20', uid: 'v', shopId: 's1', sellerName: 'V', day: '2026-12-20', isOpen: false);

    test('la plus récente pour cette caisse', () {
      final mine = [
        request('autre', 'v_2026-12-19'),
        request('retour', 'v_2026-12-20', type: 'return'),
        request('r2', 'v_2026-12-20', status: 'rejected'),
        request('r1', 'v_2026-12-20', status: 'approved'),
      ];
      expect(lastReopenRequest(mine, till)?.id, 'r2');
      expect(lastReopenRequest(const [], till), isNull);
    });
  });
}
