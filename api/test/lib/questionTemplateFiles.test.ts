/** The csv templates under site/templates/ (served as Static Assets) are what the API's template route answers. */
import { describe, expect, it } from 'vitest';
import zh from '../../../site/templates/question-import-template.csv?raw';
import en from '../../../site/templates/question-import-template-en.csv?raw';
import { questionTemplate } from '../../src/services/activities/questionImport';

describe('static question-import templates', () => {
  it('csv files match questionTemplate()', () => {
    expect(zh).toBe(questionTemplate('csv', 'zh').body);
    expect(en).toBe(questionTemplate('csv', 'en').body);
  });
});
