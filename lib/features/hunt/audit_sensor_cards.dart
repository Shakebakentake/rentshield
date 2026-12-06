// Live-viewing sensor cards: ambient noise meter, compass sunlight finder and
// network check. Each falls back to manual entry where the sensor is unavailable (web).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/hunt/flat_scorer.dart';
import '../../state/app_scope.dart';
import '../../ui/widgets.dart';
import 'hunt_widgets.dart';

const _sampleDuration = Duration(seconds: 10);

/// Samples the microphone for ~10 s and saves the average dB, or takes a manual reading.
class NoiseMeterCard extends StatefulWidget {
  const NoiseMeterCard({super.key, required this.flat});
  final FlatCandidate flat;

  @override
  State<NoiseMeterCard> createState() => _NoiseMeterCardState();
}

class _NoiseMeterCardState extends State<NoiseMeterCard> {
  StreamSubscription<double>? _sub;
  Timer? _timer;
  final _samples = <double>[];
  double? _live;
  bool _liveFailed = false;
  late double _manual = (widget.flat.noiseDb ?? 50).clamp(30, 90).toDouble();

  bool get _sampling => _sub != null;

  void _start() {
    _samples.clear();
    final stream = AppScope.of(context).services.sensors.noiseDb();
    setState(() {
      _live = null;
      _sub = stream.listen(
        (db) {
          if (db.isFinite && mounted) setState(() => _samples.add(_live = db));
        },
        onError: (Object e) {
          _cancel();
          if (!mounted) return;
          setState(() => _liveFailed = true);
          showSnack(context, 'Microphone unavailable - enter the level manually.');
        },
        onDone: _finish,
      );
    });
    _timer = Timer(_sampleDuration, _finish);
  }

  void _cancel() {
    _sub?.cancel();
    _sub = null;
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _finish() async {
    if (!_sampling) return;
    _cancel();
    if (!mounted) return;
    setState(() {});
    if (_samples.isEmpty) return showSnack(context, 'No reading captured. Try again or enter it manually.');
    final avg = _samples.reduce((a, b) => a + b) / _samples.length;
    await _save(avg);
  }

  Future<void> _save(double db) async {
    await AppScope.of(context).hunt.patchFlat(widget.flat.id, (f) => f.copyWith(noiseDb: db));
    if (mounted) showSnack(context, 'Saved ${db.round()} dB (${NoiseVerdict.of(db).label})');
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final live = AppScope.of(context).services.sensors.supportsLiveNoise && !_liveFailed;
    final saved = widget.flat.noiseDb;
    final shown = live ? (_live ?? saved) : _manual;
    final t = Theme.of(context).textTheme;
    return SectionCard(
      title: 'Ambient noise',
      subtitle: 'Measure with windows open, ideally at rush hour',
      icon: Icons.graphic_eq_rounded,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: _DbGauge(db: shown)),
        const SizedBox(height: 8),
        if (live) ...[
          if (_sampling) ...[
            LinearProgressIndicator(semanticsLabel: 'Sampling noise'),
            const SizedBox(height: 4),
            Text('Sampling for 10 s... ${_samples.length} readings', style: t.bodySmall, textAlign: TextAlign.center),
          ],
          const SizedBox(height: 8),
          Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
            _sampling
                ? FilledButton.tonalIcon(onPressed: _finish, icon: const Icon(Icons.stop_rounded), label: const Text('Stop & save'))
                : FilledButton.icon(onPressed: _start, icon: const Icon(Icons.mic_rounded), label: const Text('Start 10 s sample')),
          ]),
        ] else ...[
          Text('Live microphone metering is not available here. Use a sound-meter app and enter the level:',
              style: t.bodySmall),
          Slider(
            min: 30,
            max: 90,
            divisions: 60,
            value: _manual,
            label: '${_manual.round()} dB',
            semanticFormatterCallback: (v) => '${v.round()} decibels',
            onChanged: (v) => setState(() => _manual = v),
            onChangeEnd: _save,
          ),
        ],
        if (saved != null)
          Text('Saved reading: ${saved.round()} dB · ${NoiseVerdict.of(saved).label}',
              style: t.bodyMedium, textAlign: TextAlign.center),
      ]),
    );
  }
}

/// Half-circle gauge for 30-90 dB with the numeric value and Quiet/Moderate/Loud verdict.
class _DbGauge extends StatelessWidget {
  const _DbGauge({required this.db});
  final double? db;

  @override
  Widget build(BuildContext context) {
    final v = db;
    final verdict = v == null ? null : NoiseVerdict.of(v);
    final color = switch (verdict) {
      NoiseVerdict.quiet => scoreColor(100),
      NoiseVerdict.moderate => scoreColor(50),
      NoiseVerdict.loud => scoreColor(0),
      null => Theme.of(context).colorScheme.outline,
    };
    final t = Theme.of(context).textTheme;
    return Semantics(
      label: v == null ? 'No noise reading yet' : 'Noise ${v.round()} decibels, ${verdict!.label}',
      child: SizedBox(
        width: 200,
        height: 116,
        child: CustomPaint(
          painter: _ArcPainter(
            fraction: v == null ? 0 : ((v - 30) / 60).clamp(0.0, 1.0),
            color: color,
            track: Theme.of(context).colorScheme.surfaceContainerHighest,
          ),
          child: Align(
            alignment: const Alignment(0, 0.7),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(v == null ? '-- dB' : '${v.round()} dB', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              Text(verdict?.label ?? 'Not measured', style: t.labelMedium?.copyWith(color: color)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.fraction, required this.color, required this.track});
  final double fraction;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 14.0;
    final r = math.min(size.width / 2, size.height) - stroke / 2;
    final rect = Rect.fromCircle(center: Offset(size.width / 2, size.height - stroke / 2), radius: r);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, math.pi, math.pi, false, p..color = track);
    if (fraction > 0) canvas.drawArc(rect, math.pi, math.pi * fraction, false, p..color = color);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.fraction != fraction || old.color != color || old.track != track;
}

/// Live compass heading of the balcony / main window, or a manual 8-way picker.
class CompassCard extends StatefulWidget {
  const CompassCard({super.key, required this.flat});
  final FlatCandidate flat;

  @override
  State<CompassCard> createState() => _CompassCardState();
}

class _CompassCardState extends State<CompassCard> {
  /// Live heading stream; null in manual mode. Recreated on every switch back to
  /// live because sensor streams may be single-subscription.
  Stream<double>? _heading;
  bool _manual = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sensors = AppScope.of(context).services.sensors;
    if (sensors.supportsCompass && !_manual) _heading ??= sensors.compassHeading();
  }

  void _toggleManual() => setState(() {
        _manual = !_manual;
        _heading = _manual ? null : AppScope.of(context).services.sensors.compassHeading();
      });

  Future<void> _save(double degrees) async {
    await AppScope.of(context).hunt.patchFlat(widget.flat.id, (f) => f.copyWith(facingDegrees: degrees));
    if (mounted) showSnack(context, 'Saved facing: ${Direction8.fromDegrees(degrees).label}');
  }

  @override
  Widget build(BuildContext context) {
    final saved = widget.flat.facingDegrees;
    final t = Theme.of(context).textTheme;
    final stream = _heading;
    final hasCompass = AppScope.of(context).services.sensors.supportsCompass;
    return SectionCard(
      title: 'Sunlight finder',
      subtitle: 'Which way the balcony / main window faces',
      icon: Icons.wb_sunny_outlined,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (stream == null)
          _DirectionPicker(selected: saved == null ? null : Direction8.fromDegrees(saved), onPick: _save)
        else
          StreamBuilder<double>(
            stream: stream,
            builder: (context, snap) {
              if (snap.hasError) {
                return _DirectionPicker(selected: saved == null ? null : Direction8.fromDegrees(saved), onPick: _save);
              }
              final h = snap.data;
              if (h == null) return const Center(child: Text('Waiting for compass... move the phone in a figure 8.'));
              return _LiveCompass(heading: h, onSave: () => _save(h));
            },
          ),
        if (hasCompass)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _toggleManual,
              child: Text(_manual ? 'Use live compass' : 'Pick direction manually'),
            ),
          ),
        if (saved != null) ...[
          const Divider(),
          _SunVerdict(direction: Direction8.fromDegrees(saved), prefix: 'Saved: '),
        ] else
          Text('Not saved yet.', style: t.bodySmall),
      ]),
    );
  }
}

class _LiveCompass extends StatelessWidget {
  const _LiveCompass({required this.heading, required this.onSave});
  final double heading;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final dir = Direction8.fromDegrees(heading);
    final c = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Stand at the balcony / main window, face outward and hold the phone flat.',
          style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 8),
      Center(
        child: SizedBox(
          width: 120,
          height: 120,
          child: Stack(alignment: Alignment.center, children: [
            Transform.rotate(
              angle: -heading * math.pi / 180,
              child: Icon(Icons.explore_outlined, size: 112, color: c.outline),
            ),
            Icon(Icons.navigation_rounded, size: 40, color: c.primary),
          ]),
        ),
      ),
      Text('${heading.round()}° · ${dir.label}',
          textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
      _SunVerdict(direction: dir),
      const SizedBox(height: 8),
      Wrap(alignment: WrapAlignment.center, children: [
        FilledButton.icon(onPressed: onSave, icon: const Icon(Icons.save_outlined), label: const Text('Save facing')),
      ]),
    ]);
  }
}

class _DirectionPicker extends StatelessWidget {
  const _DirectionPicker({required this.selected, required this.onPick});
  final Direction8? selected;
  final ValueChanged<double> onPick;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Pick the direction your balcony / main window faces (use any compass app):',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final d in Direction8.values)
            ChoiceChip(label: Text(d.label), selected: d == selected, onSelected: (_) => onPick(d.index * 45.0)),
        ]),
      ]);
}

class _SunVerdict extends StatelessWidget {
  const _SunVerdict({required this.direction, this.prefix = ''});
  final Direction8 direction;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final (score, reason) = FlatScorer.sunPreference[direction]!;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.wb_sunny_rounded, size: 18, color: scoreColor(score)),
        const SizedBox(width: 6),
        Expanded(
          child: Text('$prefix${direction.label}-facing · sun score $score\n$reason', style: t.bodyMedium),
        ),
      ]),
    );
  }
}

/// Latency probe plus an optional manually entered download speed.
class NetworkCheckCard extends StatefulWidget {
  const NetworkCheckCard({super.key, required this.flat});
  final FlatCandidate flat;

  @override
  State<NetworkCheckCard> createState() => _NetworkCheckCardState();
}

class _NetworkCheckCardState extends State<NetworkCheckCard> {
  late final _mbps = TextEditingController(text: widget.flat.downlinkMbps?.toStringAsFixed(0) ?? '');
  List<int>? _samples;

  @override
  void dispose() {
    _mbps.dispose();
    super.dispose();
  }

  Future<void> _ping() async {
    final app = AppScope.of(context);
    final r = await app.services.sensors.pingLatency();
    final median = r.medianMs;
    if (!mounted) return;
    if (median == null) {
      return showSnack(context, 'No response - you look offline here. Poor signal is worth noting.');
    }
    setState(() => _samples = r.samplesMs);
    await app.hunt.patchFlat(widget.flat.id, (f) => f.copyWith(latencyMs: median.toDouble()));
  }

  Future<void> _saveMbps() async {
    final v = parseAmount(_mbps.text);
    if (v == null || v < 0) return showSnack(context, 'Enter the download speed in Mbps, e.g. 50.');
    await AppScope.of(context).hunt.patchFlat(widget.flat.id, (f) => f.copyWith(downlinkMbps: v));
    if (mounted) showSnack(context, 'Saved ${v.toStringAsFixed(0)} Mbps');
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.flat;
    final score = FlatScorer.networkScore(latencyMs: f.latencyMs, downlinkMbps: f.downlinkMbps);
    final t = Theme.of(context).textTheme;
    return SectionCard(
      title: 'Network check',
      subtitle: 'Run it inside the flat, away from the door',
      icon: Icons.network_check_rounded,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(children: [AsyncActionButton(label: 'Run network check', icon: Icons.speed_rounded, onPressed: _ping)]),
        const SizedBox(height: 12),
        if (f.latencyMs != null) KeyValueRow('Median latency', '${f.latencyMs!.round()} ms'),
        if (_samples != null) KeyValueRow('Samples', '${_samples!.join(', ')} ms'),
        if (f.downlinkMbps != null) KeyValueRow('Download speed', '${f.downlinkMbps!.toStringAsFixed(0)} Mbps'),
        if (score != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text('Verdict: ${NetworkVerdict.of(score).label} (${score.round()}/100)',
                style: t.titleSmall?.copyWith(color: scoreColor(score))),
          )
        else
          Text('Not measured yet.', style: t.bodySmall),
        const SizedBox(height: 8),
        TextField(
          controller: _mbps,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Download speed (Mbps, optional)',
            helperText: 'From any speed-test app',
            suffixIcon: IconButton(tooltip: 'Save speed', icon: const Icon(Icons.check_rounded), onPressed: _saveMbps),
          ),
          onSubmitted: (_) => _saveMbps(),
        ),
      ]),
    );
  }
}
