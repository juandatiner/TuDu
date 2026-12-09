import 'package:flutter_test/flutter_test.dart';
import 'package:admin/config.dart';

/// Regla #1 de CLAUDE.md: el panel admin consume el backend de users (3000)
/// para fotos y KYC de clientes, el de aliados (3002) para KYC/servicios de
/// aliados, y el suyo (3003) solo para login y CRUD de admins.
void main() {
  test('puertos de los 3 backends', () {
    expect(Config.port, 3000);
    expect(Config.alliesPort, 3002);
    expect(Config.adminPort, 3003);
  });

  test('cada URL apunta a su puerto', () {
    expect(Config.baseUrl, endsWith(':3000'));
    expect(Config.alliesBaseUrl, endsWith(':3002'));
    expect(Config.adminBaseUrl, endsWith(':3003'));
  });
}
