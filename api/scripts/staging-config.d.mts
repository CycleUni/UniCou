export interface StagingSettings {
  account_id: string;
  hyperdrive_id: string;
  kv_id: string;
  database_host: string;
  host: string;
  auth_service?: string;
  vars: Record<string, string>;
}
export function stagingConfig(production: Record<string, unknown>, staging: StagingSettings): Record<string, unknown>;
export function missingStagingIds(staging: StagingSettings): string[];
export function assertStagingDatabase(url: string | undefined, staging: StagingSettings): void;
