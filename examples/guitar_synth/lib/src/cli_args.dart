import 'package:args/args.dart';

/// Builds the CLI [ArgParser] for `guitar_synth`.
ArgParser buildGuitarSynthArgParser() => ArgParser()
  ..addOption(
    'input',
    abbr: 'i',
    valueHelp: 'deviceId',
    help: 'Target cpal input device ID (skips interactive picker).',
  )
  ..addOption(
    'output',
    abbr: 'o',
    valueHelp: 'deviceId',
    help: 'Target cpal output device ID (defaults to system default output).',
  )
  ..addOption(
    'buffer',
    abbr: 'b',
    defaultsTo: '2048',
    help: 'CPAL ring-buffer size in frames (lower = less latency).',
  )
  ..addFlag(
    'devices',
    abbr: 'l',
    negatable: false,
    help: 'List available cpal audio devices and exit.',
  )
  ..addFlag(
    'help',
    abbr: 'h',
    negatable: false,
    help: 'Show usage information.',
  );
