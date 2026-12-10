// PDF pages to images, in the teacher's browser (SDD §22.51.3). Loaded only when a PDF is uploaded.
// pdf.js comes from /pdfjs/ on this origin (copied from the pdfjs-dist package by scripts/build-site.sh).
const base = new URL('./pdfjs/', import.meta.url).href;

/** Long edge of a page image, in pixels: sharp on a 1080p projector. */
const LONG_EDGE = 1600;

export async function openPdf(data) {
  const pdfjs = await import(`${base}pdf.min.mjs`);
  pdfjs.GlobalWorkerOptions.workerSrc = `${base}pdf.worker.min.mjs`;
  const task = pdfjs.getDocument({
    data,
    cMapUrl: `${base}cmaps/`,
    cMapPacked: true,
    standardFontDataUrl: `${base}standard_fonts/`,
    wasmUrl: `${base}wasm/`,
    isEvalSupported: false,
    enableXfa: false,
  });
  const doc = await task.promise;
  return {
    pageCount: doc.numPages,
    renderPage: (n, maxBytes) => renderPage(doc, n, maxBytes),
    close: () => task.destroy(),
  };
}

const toBlob = (canvas, type, quality) => new Promise((resolve) => canvas.toBlob(resolve, type, quality));

/** The page as `{bytes, type}` no larger than maxBytes, or null when even the smallest try is too large. */
async function renderPage(doc, n, maxBytes) {
  const page = await doc.getPage(n);
  const natural = page.getViewport({ scale: 1 });
  for (const edge of [LONG_EDGE, 1200, 900]) {
    const viewport = page.getViewport({ scale: edge / Math.max(natural.width, natural.height) });
    const canvas = document.createElement('canvas');
    canvas.width = Math.ceil(viewport.width);
    canvas.height = Math.ceil(viewport.height);
    await page.render({ canvas, canvasContext: canvas.getContext('2d'), viewport, background: '#ffffff' }).promise;
    for (const quality of [0.85, 0.65, 0.45]) {
      let blob = await toBlob(canvas, 'image/webp', quality);
      // Safari cannot write WebP and silently hands back a PNG.
      if (blob?.type !== 'image/webp') blob = await toBlob(canvas, 'image/jpeg', quality);
      if (blob && blob.size <= maxBytes) return { bytes: new Uint8Array(await blob.arrayBuffer()), type: blob.type };
    }
  }
  return null;
}
