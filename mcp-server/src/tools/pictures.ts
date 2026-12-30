/** Pictures of questions. The file never passes through here: the tool hands out a ticket, and the app's shell or the person sends it. */
import * as z from 'zod';
import { ToolError } from './api';
import { courseId, defineTool, type Tool } from './define';

const PURPOSES = { question_set: 'set_media', course_question: 'item_media', course_option: 'option_media' } as const;

export const pictureTools: Tool[] = [
  defineTool(['me:library', 'teacher:draft', 'teacher:content'], 'request_picture_upload', {
    title: ['取得圖片上傳憑證', 'Get a ticket to upload a picture'],
    description:
      'Get a ticket to upload one picture for a question. Then send the file with the curl line of the answer, and only after that worked use file_id as media_file_id of the question or option. Never put picture data into the arguments of a tool. Ask for a ticket only when the file is ready: each is for one file, lasts minutes, and only some can be open at a time. By itself an uploaded picture changes nothing.',
    input: () =>
      z.object({
        purpose: z
          .enum(['question_set', 'course_question', 'course_option'])
          .describe(
            'Where it will be shown. question_set: in a question set of the user’s own, on a question or an option. course_question, course_option: on a question, or on an option, of a course the user teaches.',
          ),
        course_id: courseId.optional().describe('Required for course_question and course_option: that course, from list_my_courses.'),
        content_type: z.enum(['image/jpeg', 'image/png', 'image/webp', 'image/heic']).describe('What the file really is.'),
        size: z.number().int().min(1).describe('Exact size of the file in bytes, read from the file, not estimated. At most 10 MB.'),
        name: z.string().trim().min(1).max(200).optional().describe('File name, without a path.'),
      }),
    effect: 'create',
    async run({ purpose, course_id, ...file }, api) {
      const ofCourse = purpose !== 'question_set';
      if (ofCourse && course_id === undefined) throw new ToolError(`Give the course_id for ${purpose}.`, 400);
      const made = await api.post('/uploads', { purpose: PURPOSES[purpose], ...file, ...(ofCourse ? { course_id } : {}) });
      const url = new URL(String(made.upload_url), api.origin).href;
      const headers = [`Authorization: Upload ${String(made.upload_token)}`, `Content-Type: ${file.content_type}`];
      return {
        file_id: made.file_id,
        method: 'PUT',
        upload_url: url,
        headers,
        expires_at: Date.now() + Number(made.expires_in) * 1000,
        // Double quotes work in every shell; -T sends the length, which UniCou requires.
        curl: `curl -sS -X PUT ${headers.map((h) => `-H "${h}"`).join(' ')} -T "PATH_TO_PICTURE" "${url}"`,
        next: 'Replace PATH_TO_PICTURE and run the line. It worked when the answer holds the file_id. If you cannot run commands, give the user the line, or save the question without the picture and tell them to add it in UniCou.',
        secret: 'The Authorization header is a short-lived credential for exactly this file. Do not store it or send it anywhere else.',
      };
    },
  }),
];
