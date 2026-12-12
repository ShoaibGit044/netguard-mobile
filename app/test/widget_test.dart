import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/app.dart';

void main() {
  testWidgets('shows a clear message when Firebase is not configured', (tester) async {
    await tester.pumpWidget(const NetGuardApp(startupError: 'Firebase is not configured yet.'));
    expect(find.textContaining('not configured'), findsOneWidget);
  });
}
