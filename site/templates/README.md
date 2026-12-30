Question-import and roster-import templates served as Static Assets at `/templates/` (build-site.sh copies this folder).
They are the bytes `questionTemplate()` (api/src/services/activities/questionImport.ts) and `rosterTemplate()`
(api/src/services/roster/importParse.ts) produce. The csv files are
checked against them by api/test/lib/questionTemplateFiles.test.ts; after changing a template, regenerate its files
(esbuild-bundle a script that calls the function for csv/xlsx x zh/en (x full/numbers) and writes each `name`).
