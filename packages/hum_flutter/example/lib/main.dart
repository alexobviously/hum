import 'package:hum/hum.dart';
import 'package:hum_flutter/hum_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'sequencer_state.dart';
import 'widgets/automation_editor.dart';
import 'widgets/controls_panel.dart';
import 'widgets/sequencer_grid.dart';

void main() {
  runApp(const HumSequencerApp());
}

class const HumSequencerApp({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hum Step Sequencer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: .fromSeed(
          seedColor: const Color(0xffabe188),
          brightness: MediaQuery.of(context).platformBrightness,
        ),
        useMaterial3: true,
      ),
      home: const SequencerPage(),
    );
  }
}

class const SequencerPage({super.key}) extends StatefulWidget {
  @override
  State<SequencerPage> createState() => _SequencerPageState();
}

class _SequencerPageState extends State<SequencerPage> {
  final _audio = HumAudioController();
  final _state = SequencerState();

  @override
  void dispose() {
    _audio.dispose();
    super.dispose();
  }

  void _syncTransport() {
    final TransportController? transport = _audio.transport;
    if (transport == null) return;
    transport
      ..setTempo(Tempo(_state.bpm))
      ..setLoopBeats(startBeat: 0.0, endBeat: SequencerState.loopBeats);
  }

  void _syncGraph() {
    setState(() {});
    final session = _audio.session;
    if (session == null) return;
    _syncTransport();
    _audio.setGraph(root: _state.buildGraph(session));
  }

  Future<void> _togglePlay() async {
    if (_audio.isPlaying || _audio.isStarting) {
      await _audio.stop();
      return;
    }
    try {
      await _audio.start(buildGraph: _state.buildGraph);
      _syncTransport();
      _audio.transport?.play();
    } catch (_) {
      // Error is already stored on `_audio.lastError`.
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _audio,
      builder: (context, _) {
        final wide = MediaQuery.sizeOf(context).width >= 780;
        final seq = _state.playheadSequencer;
        final meter = _state.masterMeter;
        final spectrum = _state.masterSpectrum;
        final playheadChannel = _audio.isPlaying && seq != null
            ? _audio.telemetryOf(seq)
            : null;
        final meterChannel = _audio.isPlaying && meter != null
            ? _audio.telemetryOf(meter)
            : null;
        final spectrumChannel = _audio.isPlaying && spectrum != null
            ? _audio.telemetryOf(spectrum)
            : null;

        final controls = ControlsPanel(
          audio: _audio,
          state: _state,
          meterChannel: meterChannel,
          spectrumChannel: spectrumChannel,
          onTogglePlay: _togglePlay,
          onRandomizeSettings: () {
            _state.randomizeSettings();
            _syncGraph();
          },
          onChanged: _syncGraph,
        );

        final grid = TelemetryBuilder<int>(
          channel: playheadChannel,
          buildWhen: (prev, next) => prev != next,
          builder: (_, activeStep, _) => SequencerGrid(
            state: _state,
            activeStep: _audio.isPlaying ? activeStep : null,
            onToggleCell: (step, noteIdx) {
              _state.toggleCell(step, noteIdx);
              _syncGraph();
            },
            onRandomize: () {
              _state.randomizeSequence();
              _syncGraph();
            },
            onClear: () {
              _state.clearSequence();
              _syncGraph();
            },
          ),
        );

        final automationEditor = _state.automations.isNotEmpty
            ? AutomationEditor(
                state: _state,
                transport: _audio.transport,
                onChanged: _syncGraph,
              )
            : null;

        final mainWorkspace = SingleChildScrollView(
          child: Column(
            mainAxisSize: .min,
            children: [
              Center(child: grid),
              if (automationEditor != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: automationEditor,
                ),
            ],
          ),
        );

        return Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
          body: SafeArea(
            child: wide
                ? Row(
                    children: [
                      SizedBox(width: 300, child: controls),
                      Expanded(child: Center(child: mainWorkspace)),
                    ],
                  )
                : ListView(
                    padding: const .all(16),
                    children: [
                      grid,
                      ?automationEditor,
                      const SizedBox(height: 12),
                      controls,
                    ],
                  ),
          ),
        );
      },
    );
  }
}
