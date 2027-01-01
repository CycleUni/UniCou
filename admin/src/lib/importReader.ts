/** The file a person chose, read in the worker; without workers (tests) on the spot. */
import { FILE_MAX, readTable, type Table } from './importFile';
import { type FileProblem, ImportFileError } from './importFileError';

export async function readFile(file: File, sheet = 0): Promise<Table> {
  // Not read at all beyond the limit.
  if (file.size > FILE_MAX) throw new ImportFileError('too_big');
  const bytes = new Uint8Array(await file.arrayBuffer());
  if (typeof Worker === 'undefined') return readTable(bytes, sheet);
  const worker = new Worker(new URL('./importFile.worker.ts', import.meta.url), { type: 'module' });
  try {
    return await new Promise<Table>((resolve, reject) => {
      worker.addEventListener('message', (e: MessageEvent<{ table?: Table; problem?: FileProblem }>) => {
        if (e.data.table !== undefined) resolve(e.data.table);
        else reject(new ImportFileError(e.data.problem ?? 'bad_file'));
      });
      worker.addEventListener('error', () => reject(new ImportFileError('bad_file')));
      worker.postMessage({ bytes, sheet }, [bytes.buffer]);
    });
  } finally {
    worker.terminate();
  }
}
