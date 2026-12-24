import type { Tool } from './define';
import { libraryTools } from './meLibrary';
import { settingsTools } from './meSettings';
import { socialTools } from './meSocial';

/** Someone's own question sets, review, settings and friends. */
export const meTools: Tool[] = [...libraryTools, ...settingsTools, ...socialTools];
