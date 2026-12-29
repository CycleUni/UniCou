/** The csv templates under site/templates/ (served as Static Assets) are what the API's template routes answer. */
import { describe, expect, it } from 'vitest';
import zh from '../../../site/templates/question-import-template.csv?raw';
import en from '../../../site/templates/question-import-template-en.csv?raw';
import rosterZh from '../../../site/templates/roster-import-template.csv?raw';
import rosterEn from '../../../site/templates/roster-import-template-en.csv?raw';
import numbersZh from '../../../site/templates/roster-numbers-template.csv?raw';
import numbersEn from '../../../site/templates/roster-numbers-template-en.csv?raw';
import { questionTemplate } from '../../src/services/activities/questionImport';
import { rosterTemplate } from '../../src/services/roster/importParse';

describe('static question-import templates', () => {
  it('csv files match questionTemplate()', () => {
    expect(zh).toBe(questionTemplate('csv', 'zh').body);
    expect(en).toBe(questionTemplate('csv', 'en').body);
  });
});

describe('static roster-import templates', () => {
  it('csv files match rosterTemplate()', () => {
    expect(rosterZh).toBe(rosterTemplate('csv', 'full', 'zh').body);
    expect(rosterEn).toBe(rosterTemplate('csv', 'full', 'en').body);
    expect(numbersZh).toBe(rosterTemplate('csv', 'numbers', 'zh').body);
    expect(numbersEn).toBe(rosterTemplate('csv', 'numbers', 'en').body);
  });
});
