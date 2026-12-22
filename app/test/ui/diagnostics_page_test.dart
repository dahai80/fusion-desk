import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/session/host_identity_store.dart';
import 'package:fusion_desk/src/session/session_coordinator.dart';
import 'package:fusion_desk/src/ui/components.dart';
import 'package:fusion_desk/src/ui/diagnostics_page.dart';
import 'package:fusion_desk/src/ui/localization.dart';
import 'package:fusion_desk/src/ui/theme.dart';
import 'package:fusion_desk/src/video/video_statistics.dart';

import '../support/session_fakes.dart';

void main() {
    testWidgets('diagnostics renders grouped StatRow cards with values', (tester) async {
        final link = FakeLink();
        final coordinator = SessionCoordinator(
            linkFactory: () async => link,
            identity: HostIdentityStore(FakeStore()),
            timerFactory: (delay, action) => FakeTimer(delay, action),
        );
        unawaited(coordinator.connect('123456'));
        await tester.pump();
        link.succeed();
        await tester.pump();
        await tester.pump();

        final stats = VideoStatistics(
            status: DecoderStatus.hardware,
            decoded: 120,
            decodeFailures: 3,
            keyframeRequests: 5,
            droppedByQueue: 2,
        );
        await tester.pumpWidget(
            MaterialApp(
                theme: fusionTheme(Brightness.light),
                home: DiagnosticsPage(
                    strings: UiStrings(UiLocale.en),
                    coordinator: coordinator,
                    readStatistics: () => stats,
                ),
            ),
        );
        await tester.pump();

        expect(find.byType(GroupedCard), findsWidgets);
        expect(find.byType(StatRow), findsWidgets);
        expect(find.text('hardware'), findsOneWidget);
        expect(find.text('120'), findsOneWidget);
        expect(find.text('3'), findsOneWidget);
        expect(find.text('5'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
    });
}
