import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

/// Spaces requests to one provider so they stay under its limit instead of
/// failing with 429s. Shared by all workers of that provider.
class RateLimiter {
  RateLimiter(this.perMinute);

  /// 0: no per-minute limit (only back-off after a 429).
  int perMinute;
  final Queue<DateTime> _sent = Queue();
  DateTime _blockedUntil = DateTime.fromMillisecondsSinceEpoch(0);
  Future<void> _chain = Future.value();

  /// Waits until one more request may go out.
  Future<void> acquire() {
    // One caller at a time decides, so the window is never overbooked.
    final next = _chain.then((_) => _wait());
    _chain = next.catchError((_) {});
    return next;
  }

  Future<void> _wait() async {
    while (true) {
      final now = DateTime.now();
      if (now.isBefore(_blockedUntil)) {
        await Future.delayed(_blockedUntil.difference(now));
        continue;
      }
      if (perMinute <= 0) return;
      while (_sent.isNotEmpty && now.difference(_sent.first) >= const Duration(minutes: 1)) {
        _sent.removeFirst();
      }
      if (_sent.length < perMinute) {
        _sent.addLast(now);
        return;
      }
      await Future.delayed(const Duration(minutes: 1) - now.difference(_sent.first) + const Duration(milliseconds: 50));
    }
  }

  /// The provider said "too many requests": nobody sends until [d] has passed.
  void backoff(Duration d) {
    final until = DateTime.now().add(d);
    if (until.isAfter(_blockedUntil)) _blockedUntil = until;
  }
}

/// Retry-After as seconds or an HTTP date; null when absent.
Duration? parseRetryAfter(String? v) {
  if (v == null || v.trim().isEmpty) return null;
  final s = int.tryParse(v.trim());
  if (s != null) return Duration(seconds: math.min(s, 3600));
  try {
    final d = DateTime.parse(v).difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  } catch (_) {
    return null;
  }
}
