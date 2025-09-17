import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

void main() => runApp(const AsyncPlaygroundApp());

class AsyncPlaygroundApp extends StatelessWidget {
  const AsyncPlaygroundApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Async Playground',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
      home: const AsyncHome(),
    );
  }
}

class AsyncHome extends StatefulWidget {
  const AsyncHome({super.key});
  @override
  State<AsyncHome> createState() => _AsyncHomeState();
}

class _AsyncHomeState extends State<AsyncHome> {
  final List<String> _logs = [];
  final _scrollController = ScrollController();
  bool _busy = false;

  // Stream demo
  StreamSubscription<int>? _progressSub;
  int _progress = 0;
  bool get _streamRunning => _progressSub != null;

  // Loading/success/error demo
  String _fetchState = 'idle';
  String? _fetchedValue;
  int _requestCounter = 0; // simple cancellation/ignore token

  // Isolate demo results
  String _mainIsolateResult = '-';
  String _bgIsolateResult = '-';

  @override
  void dispose() {
    _progressSub?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  // -------- Logging helpers --------
  void _log(String msg) {
    final ts = TimeOfDay.now();
    final s = '${ts.hour.toString().padLeft(2, '0')}:'
        '${ts.minute.toString().padLeft(2, '0')}:'
        '${DateTime.now().second.toString().padLeft(2, '0')}.'
        '${(DateTime.now().millisecond ~/ 10).toString().padLeft(2, '0')}';
    if (!mounted) return;
    setState(() {
      _logs.add('[$s] $msg');
    });
    // Auto-scroll to bottom after the frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _clearLogs() {
    setState(() => _logs.clear());
    _log('— cleared —');
  }

  // -------- Demo 1: Event loop ordering --------
  void _runOrderingDemo() {
    _log('Ordering demo: START');
    _log('sync: A');

    scheduleMicrotask(() => _log('microtask: scheduleMicrotask'));
    Future.microtask(() => _log('microtask: Future.microtask'));

    // This schedules the callback asynchronously; observe where it lands.
    Future(() => _log('async: Future((){})'));

    // Zero-delay Future and Timer use the event queue.
    Future.delayed(Duration.zero, () => _log('event queue: Future.delayed(0)'));
    Timer.run(() => _log('event queue: Timer.run'));

    _log('sync: B (end of synchronous code)');
  }

  // -------- Demo 2: Sequential vs concurrent awaits --------
  Future<void> _runSequentialVsConcurrent() async {
    if (_busy) return;
    setState(() => _busy = true);
    _log('Seq vs Concurrency: START');

    Future<String> fakeRequest(String label, int ms, {bool fail = false}) async {
      _log('  $label scheduled ($ms ms)');
      await Future.delayed(Duration(milliseconds: ms));
      if (fail) throw Exception('$label failed');
      return '$label ok';
    }

    // Sequential
    final swSeq = Stopwatch()..start();
    try {
      final a = await fakeRequest('A', 800);
      final b = await fakeRequest('B', 600);
      _log('  sequential results: [$a, $b] in ${swSeq.elapsedMilliseconds} ms');
    } catch (e) {
      _log('  sequential error: $e in ${swSeq.elapsedMilliseconds} ms');
    }

    // Concurrent
    final swCon = Stopwatch()..start();
    final fA = fakeRequest('C', 800);
    final fB = fakeRequest('D', 600);
    try {
      final results = await Future.wait([fA, fB]);
      _log('  concurrent results: $results in ${swCon.elapsedMilliseconds} ms');
    } catch (e) {
      _log('  concurrent error: $e in ${swCon.elapsedMilliseconds} ms');
    }

    _log('Seq vs Concurrency: END');
    if (mounted) setState(() => _busy = false);
  }

  // -------- Demo 3: Loading / success / error with ignore-late-results --------
  Future<void> _simulateNetworkFetch() async {
    if (_fetchState == 'loading') return;
    setState(() {
      _fetchState = 'loading';
      _fetchedValue = null;
    });
    final myToken = ++_requestCounter; // capture token

    _log('Fetch: START (token=$myToken)');
    try {
      // 20% failure chance
      final fail = Random().nextDouble() < 0.2;
      await Future.delayed(const Duration(milliseconds: 900));
      if (!mounted || myToken != _requestCounter) {
        _log('Fetch: IGNORED (outdated token=$myToken)');
        return;
      }
      if (fail) {
        setState(() => _fetchState = 'error');
        _log('Fetch: ERROR (simulated)');
      } else {
        setState(() {
          _fetchState = 'success';
          _fetchedValue = 'Here is your data at ${DateTime.now().toIso8601String()}';
        });
        _log('Fetch: SUCCESS');
      }
    } catch (e) {
      if (!mounted || myToken != _requestCounter) return;
      setState(() => _fetchState = 'error');
      _log('Fetch: ERROR $e');
    }
  }

  // -------- Demo 4: Stream ticks --------
  void _startStream() {
    if (_streamRunning) return;
    _progress = 0;
    _log('Stream: START');
    _progressSub = Stream<int>.periodic(const Duration(milliseconds: 300), (i) => i + 1)
        .take(10)
        .listen(
      (value) {
        if (!mounted) return;
        setState(() => _progress = value);
        _log('Stream: tick $value');
      },
      onDone: () {
        _log('Stream: DONE');
        _progressSub?.cancel();
        _progressSub = null;
        if (mounted) setState(() {});
      },
      onError: (e) {
        _log('Stream: ERROR $e');
      },
    );
    setState(() {});
  }

  void _stopStream() {
    _progressSub?.cancel();
    _progressSub = null;
    _log('Stream: STOPPED');
    setState(() {});
  }

  // -------- Demo 5: CPU-bound work on main vs isolate --------
  static int expensiveFib(int n) {
    // Intentionally naive to simulate CPU load.
    if (n <= 1) return n;
    return expensiveFib(n - 1) + expensiveFib(n - 2);
  }

  Future<void> _runOnMainIsolate() async {
    if (_busy) return;
    setState(() => _busy = true);
    _log('Main isolate compute: START');
    final sw = Stopwatch()..start();
    // WARNING: This blocks the UI thread briefly.
    final result = expensiveFib(40);
    final ms = sw.elapsedMilliseconds;
    _log('Main isolate compute: DONE in ${ms}ms (fib40=$result)');
    if (!mounted) return;
    setState(() {
      _mainIsolateResult = 'fib40=$result in ${ms}ms';
      _busy = false;
    });
  }

  Future<void> _runOnBackgroundIsolate() async {
    if (_busy) return;
    setState(() => _busy = true);
    _log('Background isolate compute: START');
    final sw = Stopwatch()..start();
    final result = await compute(_computeEntry, 42); // runs on a helper isolate
    final ms = sw.elapsedMilliseconds;
    _log('Background isolate compute: DONE in ${ms}ms (fib42=$result)');
    if (!mounted) return;
    setState(() {
      _bgIsolateResult = 'fib42=$result in ${ms}ms';
      _busy = false;
    });
  }

  // Top-level/static entry for compute()
  static int _computeEntry(int n) => expensiveFib(n);

  // -------- UI --------
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Flutter Async Playground'),
        actions: [
          IconButton(
            onPressed: _busy ? null : _clearLogs,
            tooltip: 'Clear logs',
            icon: const Icon(Icons.delete_sweep),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _Section(
                  title: '1) Event Loop Ordering',
                  subtitle:
                      'See how microtasks and event-queue jobs interleave with synchronous code.',
                  children: [
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton(
                        onPressed: _runOrderingDemo,
                        child: const Text('Run ordering demo'),
                      ),
                    ]),
                  ],
                ),
                _Section(
                  title: '2) Sequential vs Concurrent Await',
                  subtitle:
                      'Compare wall-clock time for back-to-back awaits vs starting both and awaiting together.',
                  children: [
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton(
                        onPressed: _busy ? null : _runSequentialVsConcurrent,
                        child: const Text('Run comparison'),
                      ),
                    ]),
                  ],
                ),
                _Section(
                  title: '3) Loading / Success / Error (with ignore-late-results)',
                  subtitle:
                      'Simulated fetch that might fail; repeated clicks ignore outdated results.',
                  children: [
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton(
                        onPressed: _simulateNetworkFetch,
                        child: const Text('Fetch data'),
                      ),
                      Text('State: $_fetchState'),
                    ]),
                    if (_fetchState == 'loading')
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: LinearProgressIndicator(),
                      ),
                    if (_fetchState == 'success' && _fetchedValue != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(_fetchedValue!,
                            style: TextStyle(color: cs.primary)),
                      ),
                    if (_fetchState == 'error')
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text('Something went wrong.',
                            style: TextStyle(color: Colors.red)),
                      ),
                  ],
                ),
                _Section(
                  title: '4) Stream Ticks',
                  subtitle:
                      'Start a periodic stream (10 ticks). Observe ticks and completion.',
                  children: [
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton(
                        onPressed: _streamRunning ? null : _startStream,
                        child: const Text('Start stream'),
                      ),
                      OutlinedButton(
                        onPressed: _streamRunning ? _stopStream : null,
                        child: const Text('Stop'),
                      ),
                      Text('Progress: $_progress / 10'),
                    ]),
                  ],
                ),
                _Section(
                  title: '5) CPU-bound: Main vs Background Isolate',
                  subtitle:
                      'Naive Fibonacci (CPU-heavy). Run on main (blocks UI briefly) vs on background isolate.',
                  children: [
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton(
                        onPressed: _busy ? null : _runOnMainIsolate,
                        child: const Text('Run on main isolate'),
                      ),
                      FilledButton.tonal(
                        onPressed: _busy ? null : _runOnBackgroundIsolate,
                        child: const Text('Run on background (compute)'),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    Text('Main isolate:  $_mainIsolateResult'),
                    Text('Background:    $_bgIsolateResult'),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Logs',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(minHeight: 180, maxHeight: 260),
                  decoration: BoxDecoration(
                    border: Border.all(color: cs.outlineVariant),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(8),
                    itemCount: _logs.length,
                    itemBuilder: (_, i) => Text(_logs[i],
                        style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> children;
  const _Section({
    required this.title,
    required this.children,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHigh,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleLarge),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(subtitle!, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }
}
