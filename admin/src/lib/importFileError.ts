/** Why a school's file cannot be read (SDD §22.117). */
export type FileProblem =
  'too_big' | 'old_excel' | 'bad_file' | 'encoding' | 'macros' | 'external' | 'unpacked' | 'too_many_rows' | 'browser';

export class ImportFileError extends Error {
  constructor(readonly problem: FileProblem) {
    super(problem);
  }
}
