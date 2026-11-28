import {
  closeSync, existsSync, fsyncSync, linkSync, mkdtempSync, openSync, readSync,
  rmdirSync, statSync, unlinkSync, writeFileSync,
} from 'node:fs';
import { dirname, join, resolve } from 'node:path';

const EMPTY = new Uint8Array(0);

export function openReader(path, chunkSize) {
  const stats = statSync(path);
  if (!stats.isFile()) throw new Error('ADI input must be a regular file');
  const fd = openSync(path, 'r');
  const buffer = Buffer.allocUnsafe(chunkSize);
  return {
    next() {
      const read = readSync(fd, buffer, 0, buffer.length, null);
      if (read === 0) return EMPTY;
      return buffer.subarray(0, read);
    },
    close() {
      closeSync(fd);
    },
  };
}

export function openStage(output) {
  const destination = resolve(output);
  if (existsSync(destination)) throw new Error('output already exists');
  const directory = mkdtempSync(join(dirname(destination), '.logharbor-'));
  const temporary = join(directory, 'content');
  let fd;
  try {
    fd = openSync(temporary, 'wx');
  } catch (error) {
    rmdirSync(directory);
    throw error;
  }
  let published = false;
  let disposed = false;

  const close = () => {
    if (fd !== undefined) {
      const current = fd;
      fd = undefined;
      closeSync(current);
    }
  };
  return {
    append(text) {
      writeFileSync(fd, text, { encoding: 'utf8' });
    },
    commit() {
      fsyncSync(fd);
      close();
      // Linking a complete local file prevents partial writes and refuses to
      // replace an existing destination, including one created after staging.
      linkSync(temporary, destination);
      published = true;
    },
    unpublish() {
      if (!published || !existsSync(destination) || !existsSync(temporary)) return;
      const link = statSync(destination, { bigint: true });
      const source = statSync(temporary, { bigint: true });
      if (link.dev === source.dev && link.ino === source.ino) unlinkSync(destination);
      published = false;
    },
    dispose() {
      if (disposed) return;
      disposed = true;
      close();
      unlinkSync(temporary);
      rmdirSync(directory);
    },
  };
}

export function saveResult(output, report, response) {
  const { output: contents, ...summary } = response;
  if (report && resolve(report) === resolve(output)) {
    throw new Error('report path must be distinct from output');
  }
  const data = openStage(output);
  let audit;
  try {
    if (report) {
      audit = openStage(report);
      audit.append(JSON.stringify(summary, null, 2) + '\n');
    }
    data.append(contents);
    audit?.commit();
    data.commit();
    return summary;
  } catch (error) {
    audit?.unpublish();
    throw error;
  } finally {
    try {
      audit?.dispose();
    } finally {
      data.dispose();
    }
  }
}
