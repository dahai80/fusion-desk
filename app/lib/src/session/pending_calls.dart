import 'dart:async';

final class PendingCalls {
    static const maximumPending = 64;
    final Map<int, Completer<Object?>> _calls = <int, Completer<Object?>>{};
    final Map<int, Timer> _timers = <int, Timer>{};
    int _nextId = 1;

    ({int id, Future<Object?> result}) add({Duration timeout = const Duration(seconds: 15)}) {
        if (_calls.length >= maximumPending) {
            throw const ConsoleRequestLimit();
        }
        final id = _nextId++;
        final completer = Completer<Object?>();
        _calls[id] = completer;
        _timers[id] = Timer(timeout, () {
            _calls.remove(id);
            _timers.remove(id);
            if (!completer.isCompleted) {
                completer.completeError(ConsoleRequestTimeout(id));
            }
        });
        return (id: id, result: completer.future);
    }

    bool complete(int id, Object? value) {
        final call = _calls.remove(id);
        _timers.remove(id)?.cancel();
        if (call == null) {
            return false;
        }
        call.complete(value);
        return true;
    }

    bool completeError(int id, Object error) {
        final call = _calls.remove(id);
        _timers.remove(id)?.cancel();
        if (call == null) {
            return false;
        }
        call.completeError(error);
        return true;
    }

    void failAll(Object error) {
        final calls = _calls.values.toList(growable: false);
        _calls.clear();
        for (final timer in _timers.values) {
            timer.cancel();
        }
        _timers.clear();
        for (final call in calls) {
            if (!call.isCompleted) {
                call.completeError(error);
            }
        }
    }
}

final class ConsoleRequestLimit implements Exception {
    const ConsoleRequestLimit();

    @override
    String toString() => 'Console request limit reached';
}

final class ConsoleRequestTimeout implements Exception {
    const ConsoleRequestTimeout(this.id);

    final int id;

    @override
    String toString() => 'Console request $id timed out';
}
