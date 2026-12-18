import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_boutiques/models/models.dart';

UserProfile _user(Role role, List<String> permissions, {Role? realRole}) => UserProfile(
    id: 'u', name: 'U', email: '', phone: '', role: role, realRole: realRole, shopId: 'kananga', active: true,
    permissions: permissions);

void main() {
  test('les 14 autorisations du gérant ont un libellé et une description', () {
    expect(ManagerPermission.all, hasLength(14));
    expect(ManagerPermission.all.toSet(), hasLength(14));
    for (final p in ManagerPermission.all) {
      expect(ManagerPermission.label(p), isNot(p), reason: p);
      expect(ManagerPermission.description(p), isNotEmpty, reason: p);
    }
  });

  test('un gérant n’a que les autorisations cochées, le propriétaire a tout', () {
    final none = _user(Role.manager, const []);
    final some = _user(Role.manager, const [ManagerPermission.orders]);
    final owner = _user(Role.owner, const []);
    final seller = _user(Role.seller, ManagerPermission.all);
    for (final p in ManagerPermission.all) {
      expect(none.can(p), isFalse, reason: p);
      expect(owner.can(p), isTrue, reason: p);
      expect(seller.can(p), isFalse, reason: p);
      expect(some.can(p), p == ManagerPermission.orders, reason: p);
    }
    expect(_user(Role.manager, const [], realRole: Role.admin).can(ManagerPermission.viewCosts), isTrue);
  });
}
