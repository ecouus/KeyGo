import 'package:aggregate_search/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// [home] in the app's shell, as KeyGo runs it.
Widget testApp(Widget home) => PrismApp(
  debugShowCheckedModeBanner: false,
  localizationsDelegates: const [
    KeyGoUiLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ],
  builder: (context, child) {
    final size = MediaQuery.sizeOf(context);
    return ViewScope(size: size, isMobile: size.width < 600, child: child!);
  },
  home: home,
);

/// Lays the test out on a phone, where KeyGo's sheets and pages take their
/// mobile form.
void usePhoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}
