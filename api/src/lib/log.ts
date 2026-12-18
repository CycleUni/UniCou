/**
 * Structured single-line JSON logs (SDD §19). Never log bodies, tokens, coordinates or e-mail addresses:
 * callers pass ids and codes only.
 */
import { currentRequestId } from './requestId';

export type LogLevel = 'debug' | 'info' | 'warn' | 'error' | 'fatal';

export interface LogFields {
  route?: string;
  method?: string;
  status?: number;
  ms?: number;
  user_id?: string;
  course_id?: string;
  code?: string;
  msg?: string;
  [extra: string]: unknown;
}

export function log(level: LogLevel, fields: LogFields): void {
  const request_id = currentRequestId();
  const line = JSON.stringify({ ts: new Date().toISOString(), level, ...(request_id === undefined ? {} : { request_id }), ...fields });
  if (level === 'error' || level === 'fatal') console.error(line);
  else if (level === 'warn') console.warn(line);
  else console.log(line);
}
