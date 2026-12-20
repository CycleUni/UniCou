Question-import templates served as Static Assets at `/templates/` (build-site.sh copies this folder).
They are the bytes `questionTemplate()` (api/src/services/activities/questionImport.ts) produces. The csv files are
checked against it by api/test/lib/questionTemplateFiles.test.ts; after changing the template, regenerate all four
(esbuild-bundle a script that calls `questionTemplate` for csv/xlsx x zh/en and writes each `name`).
