/** Reads the file off the page's own thread: 60,000 rows take long enough to freeze it. */
import { readTable } from './importFile';
import { ImportFileError } from './importFileError';

self.addEventListener('message', (e: MessageEvent<{ bytes: Uint8Array; sheet: number }>) => {
  void readTable(e.data.bytes, e.data.sheet).then(
    (table) => self.postMessage({ table }),
    (error: unknown) => self.postMessage({ problem: error instanceof ImportFileError ? error.problem : 'bad_file' }),
  );
});
