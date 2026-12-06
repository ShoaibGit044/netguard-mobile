import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/snapshot.dart';
import 'package:netguard/models/traffic_history.dart';
import 'package:netguard/services/app_services.dart';
import 'package:netguard/widgets/talkers_table.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppServices.traffic.history.clear();
    for (Snapshot s in loadSnapshots()) {
      AppServices.traffic.history.add(s);
    }
  });

  testWidgets('lists the busiest device first and sorts by a tapped column', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    List<TalkerRow> rows = AppServices.traffic.history.talkerRows();
    await tester.pumpWidget(themed(const TalkersTable()));
    expect(find.text('Data (total)'), findsOneWidget);
    expect(find.text(rows.first.ip), findsOneWidget);

    await tester.tap(find.text('Device'));
    await tester.pumpAndSettle();
    List<TalkerRow> byName = AppServices.traffic.history.talkerRows(sort: TalkerSort.device, ascending: true);
    Offset first = tester.getTopLeft(find.text(byName.first.ip));
    Offset second = tester.getTopLeft(find.text(byName[1].ip));
    expect(first.dy, lessThan(second.dy));
  });

  testWidgets('Now shows only the latest interval', (tester) async {
    await tester.pumpWidget(themed(const TalkersTable()));
    await tester.tap(find.text('Now'));
    await tester.pumpAndSettle();
    expect(find.text('Data (now)'), findsOneWidget);
  });
}
