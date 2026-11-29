#!/usr/bin/env node
import { readFileSync, statSync } from 'node:fs';
import { extname } from 'node:path';
import { openReader, openStage, saveResult } from './local-files.mjs';

const usage = `LogHarbor · offline ADIF interchange
  logharbor inspect INPUT [--detail]
  logharbor validate INPUT [--export]
  logharbor convert INPUT OUTPUT [--policy exact|ascii|companions] [--program NAME ...] [--allow-flat-app] [--report PATH]
  logharbor compare LEFT RIGHT [--tolerance SECONDS]
  logharbor merge LEFT RIGHT OUTPUT --report PATH [--tolerance SECONDS] [--merge preserve|left|right]

  logharbor scan INPUT [--from YYYYMMDD] [--through YYYYMMDD] [--band BAND] [--mode MODE] [--call-prefix PREFIX] [--chunk BYTES]
  logharbor stream-export INPUT OUTPUT [same filters as scan]
  logharbor archive INPUT [OUTPUT | --preview] [--from YYYYMMDD] [--through YYYYMMDD]
                    [--station STATIONS] [--call-prefix PREFIXES] [--band BANDS] [--mode MODES]
                    [--allow FIELDS] [--drop FIELDS] [--allow-field NAME ...] [--drop-field NAME ...]
                    [--group year|station|band|mode] [--report PATH]

File extensions choose the format. .adi and .adif select ADI, .adx selects ADX.
Output and report files must be new paths. Record indices in JSON are zero-based.`;

function argumentsFor(argv, { flags = [], values = [], repeatable = [] } = {}) {
  const positional = [];
  const options = new Map();
  for (let offset = 0; offset < argv.length; offset += 1) {
    const arg = argv[offset];
    if (arg === '--') {
      positional.push(...argv.slice(offset + 1));
      break;
    }
    if (!arg.startsWith('--')) {
      positional.push(arg);
      continue;
    }
    if (flags.includes(arg)) {
      options.set(arg, true);
      continue;
    }
    const repeats = repeatable.includes(arg);
    if ((!repeats && !values.includes(arg)) || offset + 1 >= argv.length || argv[offset + 1].startsWith('--')) {
      throw new Error(`invalid option ${arg}`);
    }
    offset += 1;
    if (repeats) {
      options.set(arg, [...(options.get(arg) ?? []), argv[offset]]);
    } else {
      if (options.has(arg)) throw new Error(`repeated option ${arg}`);
      options.set(arg, argv[offset]);
    }
  }
  return { positional, options };
}

function fileFormat(path) {
  const suffix = extname(path).toLowerCase();
  if (suffix === '.adi' || suffix === '.adif') return 'adi';
  if (suffix === '.adx') return 'adx';
  throw new Error(`unknown ADIF filename extension ${suffix}`);
}

function fileText(path) {
  const stats = statSync(path);
  if (!stats.isFile() || stats.size > 64 * 1024 * 1024) throw new Error('expected a file of at most 64 MiB');
  return new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(readFileSync(path));
}

function tolerance(value) {
  if (!/^\d{1,8}$/.test(value)) throw new Error('tolerance must be a nonnegative integer');
  return Number(value);
}

function requireCount(items, count) {
  if (items.length !== count) throw new Error(`expected ${count} file argument(s)`);
}

function streamOptions(options) {
  const size = options.get('--chunk') ?? '65536';
  if (!/^\d{1,7}$/.test(size) || Number(size) < 1 || Number(size) > 1048576) {
    throw new Error('chunk size must be an integer between 1 and 1048576');
  }
  const filters = ['--from', '--through', '--call-prefix', '--band', '--mode']
    .map((key) => options.get(key) ?? '');
  return { size: Number(size), filters };
}

function archiveFields(options, listOption, fieldOption) {
  const list = options.get(listOption);
  return [...(list ? list.split(',') : []), ...(options.get(fieldOption) ?? [])];
}

async function main() {
  const [command, ...rest] = process.argv.slice(2);
  if (command === '--help' || command === 'help' || command === undefined) {
    process.stdout.write(usage + '\n');
    return;
  }
  const core = await import('../_build/js/release/build/host/host.js');
  let result;
  switch (command) {
    case 'inspect': {
      const { positional, options } = argumentsFor(rest, { flags: ['--detail'] });
      requireCount(positional, 1);
      const [input] = positional;
      result = JSON.parse(core.inspect_log(fileText(input), fileFormat(input), options.has('--detail')));
      break;
    }
    case 'validate': {
      const { positional, options } = argumentsFor(rest, { flags: ['--export'] });
      requireCount(positional, 1);
      const [input] = positional;
      result = JSON.parse(core.validate_log(fileText(input), fileFormat(input), options.has('--export')));
      if (result.success && result.issue_count > 0) process.exitCode = 1;
      break;
    }
    case 'convert': {
      const { positional, options } = argumentsFor(rest, { flags: ['--allow-flat-app'], values: ['--policy', '--report'], repeatable: ['--program'] });
      requireCount(positional, 2);
      const [input, output] = positional;
      result = JSON.parse(core.convert_log(
        fileText(input), fileFormat(input), fileFormat(output),
        options.get('--policy') ?? 'exact', (options.get('--program') ?? []).join('\n'),
        options.has('--allow-flat-app'),
      ));
      if (result.success) result = saveResult(output, options.get('--report'), result);
      break;
    }
    case 'compare': {
      const { positional, options } = argumentsFor(rest, { values: ['--tolerance'] });
      requireCount(positional, 2);
      const [left, right] = positional;
      result = JSON.parse(core.compare_logs(
        fileText(left), fileFormat(left), fileText(right), fileFormat(right),
        tolerance(options.get('--tolerance') ?? '0'),
      ));
      break;
    }
    case 'merge': {
      const { positional, options } = argumentsFor(rest, { values: ['--tolerance', '--merge', '--report'] });
      requireCount(positional, 3);
      const report = options.get('--report');
      if (!report) throw new Error('merge requires a report path for conflict and provenance evidence');
      const [left, right, output] = positional;
      result = JSON.parse(core.merge_logs(
        fileText(left), fileFormat(left), fileText(right), fileFormat(right), fileFormat(output),
        tolerance(options.get('--tolerance') ?? '0'), options.get('--merge') ?? 'preserve',
      ));
      if (result.success) {
        const summary = saveResult(output, report, result);
        result = { success: true, output_records: summary.output_records, decisions: summary.decisions };
      }
      break;
    }
    case 'scan':
    case 'stream-export': {
      const { positional, options } = argumentsFor(rest, {
        values: ['--from', '--through', '--call-prefix', '--band', '--mode', '--chunk'],
      });
      const exporting = command === 'stream-export';
      requireCount(positional, exporting ? 2 : 1);
      const [input, output] = positional;
      if (fileFormat(input) !== 'adi' || (exporting && fileFormat(output) !== 'adi')) {
        throw new Error('streaming requires ADI input and output paths');
      }
      const { size, filters } = streamOptions(options);
      const reader = openReader(input, size);
      let stage;
      try {
        if (exporting) {
          stage = openStage(output);
          result = JSON.parse(core.export_chunks(reader, stage, ...filters));
        } else {
          result = JSON.parse(core.scan_chunks(reader, ...filters));
        }
      } finally {
        try {
          stage?.dispose();
        } finally {
          reader.close();
        }
      }
      break;
    }
    case 'archive': {
      const filters = ['--from', '--through', '--station', '--call-prefix', '--band', '--mode'];
      const { positional, options } = argumentsFor(rest, {
        flags: ['--preview'],
        values: [...filters, '--allow', '--drop', '--group', '--report'],
        repeatable: ['--allow-field', '--drop-field'],
      });
      const preview = options.has('--preview');
      requireCount(positional, preview ? 1 : 2);
      if (preview && options.has('--report')) throw new Error('preview writes its report to standard output');
      const [input, output] = positional;
      result = JSON.parse(core.archive_log(
        fileText(input), fileFormat(input), preview ? '' : fileFormat(output),
        ...filters.map((filter) => options.get(filter) ?? ''),
        archiveFields(options, '--allow', '--allow-field'),
        archiveFields(options, '--drop', '--drop-field'),
        options.get('--group') ?? '', preview,
      ));
      if (result.success) {
        if (preview) delete result.output;
        else result = saveResult(output, options.get('--report'), result);
      }
      break;
    }
    default:
      throw new Error(`unknown command ${command}; use --help`);
  }
  process.stdout.write(JSON.stringify(result) + '\n');
  if (!result.success) process.exitCode = 2;
}

main().catch((error) => {
  process.stderr.write(`${error.message}\n`);
  process.exitCode = 2;
});
