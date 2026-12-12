import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/utils/device_types.dart';
import 'package:netguard/widgets/ui_scale.dart';

void main() {
  group('uiScaleFor (desktop enlargement)', () {
    test('phones, tablets and laptop windows are not scaled', () {
      expect(uiScaleFor(const Size(390, 844)), 1.0);
      expect(uiScaleFor(const Size(1024, 768)), 1.0);
      expect(uiScaleFor(const Size(1280, 760)), 1.0);
      expect(uiScaleFor(Size.zero), 1.0);
    });

    test('a big window is enlarged by the smaller of its two ratios', () {
      expect(uiScaleFor(const Size(1920, 910)), closeTo(910 / 760, 1e-9)); // short: height decides
      expect(uiScaleFor(const Size(1920, 1140)), closeTo(1.5, 1e-9));
      expect(uiScaleFor(const Size(2560, 1600)), 2.0);
    });

    test('never more than the maximum, even on a huge screen', () {
      expect(uiScaleFor(const Size(7680, 4320)), maxUiScale);
    });
  });

  group('nodeRadius (topology node size by device type)', () {
    test('the gateway is always the biggest node', () {
      for (String type in deviceTypes.keys) {
        expect(nodeRadius(type, 'gateway'), greaterThanOrEqualTo(nodeRadius(type, 'local')));
      }
    });

    test('servers and computers are bigger than phones, IoT boards are the smallest', () {
      expect(nodeRadius('server', 'remote'), greaterThan(nodeRadius('phone', 'local')));
      expect(nodeRadius('computer', 'local'), greaterThan(nodeRadius('phone', 'local')));
      expect(nodeRadius('iot', 'local'), lessThan(nodeRadius('phone', 'local')));
    });

    test('every device type has a size and unknown types get the default', () {
      for (String type in deviceTypes.keys) {
        expect(nodeRadius(type, 'local'), inInclusiveRange(10, 22));
      }
      expect(nodeRadius('toaster', 'local'), 13);
    });
  });

  testWidgets('UiScale lays pages out for the smaller logical size on a big window', (tester) async {
    tester.view.physicalSize = const Size(2560, 1520);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    late Size seen;
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => UiScale(child: child!),
      home: Builder(builder: (context) {
        seen = MediaQuery.of(context).size;
        return const Scaffold(body: Center(child: Text('NetGuard')));
      }),
    ));
    expect(seen, const Size(1280, 760)); // scale 2.0
    expect(find.text('NetGuard'), findsOneWidget);
  });
}
