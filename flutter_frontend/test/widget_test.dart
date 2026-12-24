import 'package:flutter_test/flutter_test.dart';
import 'package:powershell_rmm_pro/main.dart';
import 'package:powershell_rmm_pro/services/server_management_service.dart';

void main() {
  testWidgets('shows local login without external service', (tester) async {
    await tester.pumpWidget(const RmmApp());
    expect(find.text('Operator token'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
  });
  test('rejects non-loopback configuration and short tokens', () {
    expect(
      () => ServerManagementService(
        baseUrl: 'http://example.com:8080',
        operatorToken: List.filled(32, 'a').join(),
      ),
      throwsFormatException,
    );
    expect(
      () => ServerManagementService(
        baseUrl: 'http://127.0.0.1:8080',
        operatorToken: 'short',
      ),
      throwsFormatException,
    );
  });
}
