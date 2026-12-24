final class KeyframeGate {
  static const Duration interval = Duration(milliseconds: 500);

  final Map<int, DateTime> _retryAt = <int, DateTime>{};

  // During recovery, an IDR can still be on its way behind an entire
  // video burst. A new request every 500 ms would compound that backlog.
  bool allow(int stream, DateTime now, {int? recoveryRttMs}) {
    final retry = _retryAt[stream];
    if (retry != null && now.isBefore(retry)) return false;
    final wait = recoveryRttMs == null
        ? interval
        : Duration(milliseconds: (2 * recoveryRttMs).clamp(1250, 4000));
    _retryAt[stream] = now.add(wait);
    return true;
  }

  void received(int stream) {
    _retryAt.remove(stream);
  }

  void reset() {
    _retryAt.clear();
  }
}
