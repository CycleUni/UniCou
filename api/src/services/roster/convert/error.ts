/** Why a file cannot be read, as a validation key (`roster.validation.…`). The API and the App both show its text. */
export class RosterFileError extends Error {
  constructor(readonly key: string) {
    super(key);
  }
}
