import 'package:flutter_test/flutter_test.dart';
import 'package:fusion_desk/src/input/coordinates.dart';

void main() {
    group('letterbox fit', () {
        test('landscape video letterboxes in portrait view', () {
            final mapper = ViewportMapper(videoWidth: 1920, videoHeight: 1080);
            mapper.layout(viewWidth: 400, viewHeight: 800);
            final rect = mapper.videoRect;
            expect(rect.width, 400);
            expect(rect.height, 225);
            expect(rect.left, 0);
            expect(rect.top, (800 - 225) / 2);
        });

        test('portrait video letterboxes in landscape view', () {
            final mapper = ViewportMapper(videoWidth: 1080, videoHeight: 1920);
            mapper.layout(viewWidth: 800, viewHeight: 400);
            final rect = mapper.videoRect;
            expect(rect.width, 225);
            expect(rect.height, 400);
            expect(rect.left, (800 - 225) / 2);
            expect(rect.top, 0);
        });

        test('same aspect fills the view exactly', () {
            final mapper = ViewportMapper(videoWidth: 1600, videoHeight: 900);
            mapper.layout(viewWidth: 800, viewHeight: 450);
            final rect = mapper.videoRect;
            expect(rect.left, 0);
            expect(rect.top, 0);
            expect(rect.width, 800);
            expect(rect.height, 450);
        });
    });

    group('normalized mapping', () {
        late ViewportMapper mapper;
        setUp(() {
            mapper = ViewportMapper(videoWidth: 1920, videoHeight: 1080);
            mapper.layout(viewWidth: 400, viewHeight: 800);
        });

        test('video center maps to 0.5/0.5', () {
            final remote = mapper.toRemote(const Offset(200, 400));
            expect(remote!.x, closeTo(0.5, 1e-9));
            expect(remote.y, closeTo(0.5, 1e-9));
        });

        test('letterbox bars are outside the video and never map', () {
            expect(mapper.toRemote(const Offset(200, 100)), isNull);
            expect(mapper.toRemote(const Offset(200, 760)), isNull);
            expect(mapper.toRemote(const Offset(-5, 400)), isNull);
            expect(mapper.toRemote(const Offset(405, 400)), isNull);
        });

        test('video edges clamp to 0 and 1', () {
            final rect = mapper.videoRect;
            final topLeft = mapper.toRemote(Offset(rect.left, rect.top));
            final bottomRight = mapper.toRemote(
                Offset(rect.left + rect.width, rect.top + rect.height),
            );
            expect(topLeft!.x, 0);
            expect(topLeft.y, 0);
            expect(bottomRight!.x, 1);
            expect(bottomRight.y, 1);
        });

        test('mapping is invariant to uniform pixel density scaling', () {
            final scaled = ViewportMapper(videoWidth: 1920, videoHeight: 1080);
            scaled.layout(viewWidth: 800, viewHeight: 1600);
            final base = mapper.toRemote(const Offset(300, 500));
            final doubled = scaled.toRemote(const Offset(600, 1000));
            expect(doubled!.x, base!.x);
            expect(doubled.y, base.y);
        });
    });

    group('zoom and pan', () {
        late ViewportMapper mapper;
        setUp(() {
            mapper = ViewportMapper(videoWidth: 1920, videoHeight: 1080);
        });

        test('zoom scales the video rect around the view center', () {
            mapper.layout(viewWidth: 800, viewHeight: 450, zoom: 2);
            final rect = mapper.videoRect;
            expect(rect.width, 1600);
            expect(rect.height, 900);
            expect(rect.left, -400);
            expect(rect.top, -225);
        });

        test('pan shifts the video and clamps at zoomed edges', () {
            mapper.layout(viewWidth: 800, viewHeight: 450, zoom: 2, panX: 1000);
            expect(mapper.videoRect.left, -800);
            mapper.layout(viewWidth: 800, viewHeight: 450, zoom: 2, panX: -1000);
            expect(mapper.videoRect.left, 0);
        });

        test('pan is ignored when the video fits the view', () {
            mapper.layout(viewWidth: 800, viewHeight: 450, panX: 100, panY: 100);
            final rect = mapper.videoRect;
            expect(rect.left, 0);
            expect(rect.top, 0);
        });

        test('zoomed mapping stays inside 0..1 with clamped edges', () {
            mapper.layout(viewWidth: 800, viewHeight: 450, zoom: 2);
            final remote = mapper.toRemote(const Offset(0, 225));
            expect(remote, isNotNull);
            expect(remote!.x, closeTo(0.25, 1e-9));
            expect(remote.y, closeTo(0.5, 1e-9));
        });
    });

    group('aspect changes', () {
        test('video resize refits the rect', () {
            final mapper = ViewportMapper(videoWidth: 1920, videoHeight: 1080);
            mapper.layout(viewWidth: 800, viewHeight: 450);
            expect(mapper.videoRect.height, 450);
            mapper.updateVideoSize(1080, 1920);
            expect(mapper.videoRect.width, 253.125);
            expect(mapper.videoRect.height, 450);
        });

        test('safe-area insets shrink the usable view', () {
            final mapper = ViewportMapper(videoWidth: 1920, videoHeight: 1080);
            mapper.layout(
                viewWidth: 800,
                viewHeight: 450,
                insetLeft: 20,
                insetTop: 40,
                insetRight: 20,
                insetBottom: 40,
            );
            final rect = mapper.videoRect;
            // Usable area is 760x370, so the fitted video is 657.7x370 and
            // must sit fully inside the inset origin.
            expect(rect.left, closeTo(20 + (760 - 657.777) / 2, 0.01));
            expect(rect.top, 40);
            expect(rect.width, closeTo(657.777, 0.01));
            expect(rect.height, 370);
            final remote = mapper.toRemote(rect.center);
            expect(remote!.x, closeTo(0.5, 1e-9));
            expect(remote.y, closeTo(0.5, 1e-9));
            expect(
                mapper.toRemote(Offset(rect.left - 1, rect.center.dy)),
                isNull,
            );
        });
    });

    group('local mapping', () {
        test('remote point maps back to the video rect', () {
            final mapper = ViewportMapper(videoWidth: 1920, videoHeight: 1080);
            mapper.layout(viewWidth: 400, viewHeight: 800);
            final local = mapper.toLocal(const RemotePoint(0.25, 0.75));
            final roundTrip = mapper.toRemote(local);
            expect(roundTrip!.x, closeTo(0.25, 1e-9));
            expect(roundTrip.y, closeTo(0.75, 1e-9));
        });
    });
}
