import 'package:discipline_tracker/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webtoon_reader/screens/login_screen.dart';

void main() {
  testWidgets('로그인 전에는 만화 로그인 화면을 연다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const KkdApp());
    await tester.pump();
    expect(find.byType(LoginScreen), findsOneWidget);
  });
}
