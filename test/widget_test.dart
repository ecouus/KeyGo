import 'package:aggregate_search/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('首页展示搜索输入框', (tester) async {
    await tester.pumpWidget(const SearchLauncherApp());
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Seekly'), findsOneWidget);
    expect(find.text('聚焦搜索，告别无用信息流'), findsOneWidget);
  });
}
