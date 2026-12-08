import 'dart:math' as math;
import 'dart:typed_data';

/// Linear resampler (engines all produce 24 kHz today; this keeps the
/// pipeline safe if one does not).
Int16List resample(Int16List input, int from, int to) {
  if (from == to || input.isEmpty) return input;
  final ratio = from / to;
  final n = (input.length / ratio).floor();
  final out = Int16List(n);
  for (var i = 0; i < n; i++) {
    final pos = i * ratio;
    final j = pos.floor();
    final frac = pos - j;
    final a = input[j];
    final b = j + 1 < input.length ? input[j + 1] : a;
    out[i] = (a + (b - a) * frac).round();
  }
  return out;
}

/// Brings a chunk to a common loudness (RMS about -20 dBFS) with a peak limit,
/// so voices and chunks stay level.
Int16List normalizeLoudness(Int16List s, {double targetDb = -20}) {
  if (s.isEmpty) return s;
  var sum = 0.0;
  var peak = 0;
  for (final v in s) {
    sum += v * v;
    final a = v.abs();
    if (a > peak) peak = a;
  }
  final rms = math.sqrt(sum / s.length) / 32768.0;
  if (rms < 1e-4) return s;
  final target = math.pow(10, targetDb / 20).toDouble();
  var gain = target / rms;
  if (gain > 4) gain = 4;
  if (gain < 0.25) gain = 0.25;
  final peakAfter = peak * gain;
  if (peakAfter > 32000) gain = 32000 / peak;
  final out = Int16List(s.length);
  for (var i = 0; i < s.length; i++) {
    out[i] = (s[i] * gain).round().clamp(-32768, 32767).toInt();
  }
  return out;
}

/// Trims leading/trailing near-silence so our own pauses set the rhythm.
Int16List trimSilence(Int16List s, int sampleRate, {int threshold = 300, int keepMs = 30}) {
  if (s.isEmpty) return s;
  var start = 0;
  while (start < s.length && s[start].abs() < threshold) {
    start++;
  }
  var end = s.length - 1;
  while (end > start && s[end].abs() < threshold) {
    end--;
  }
  final keep = sampleRate * keepMs ~/ 1000;
  start = math.max(0, start - keep);
  end = math.min(s.length - 1, end + keep);
  if (end <= start) return Int16List(0);
  return Int16List.sublistView(s, start, end + 1);
}

Uint8List int16ToBytes(Int16List s) => s.buffer.asUint8List(s.offsetInBytes, s.lengthInBytes);

Int16List bytesToInt16(Uint8List b) {
  final copy = Uint8List.fromList(b);
  return copy.buffer.asInt16List(0, copy.length ~/ 2);
}

Uint8List silenceBytes(int ms, int sampleRate) => Uint8List(sampleRate * ms ~/ 1000 * 2);
