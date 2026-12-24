---
name: documents
description: Work with PDF and image files in-process with nothing to install. Load it to read or extract text from a PDF, render its pages, merge or split PDFs, fill a form or create one, or to identify and edit images (resize, crop, rotate, composite, montage, strip).
metadata:
  user-invocable: "false"
---

Loading this skill gives you the `pdf` and `image_edit` tools. They run in-process
with nothing to install, and every path is relative to the workspace unless it
is absolute. Prefer them over shelling out to `pdftotext`, `convert` or a Python
script: no such program is installed on a phone or a fresh machine.

The `pdf` tool covers the ordinary work with documents: `info` for page count,
page sizes, metadata and form fields; `extract_text` for a page range such as
`"1-3,5"`; `render` to write pages as PNG or JPEG images (the first few are
attached for you to read); `merge` and `split` to combine or separate
documents; `fill_form` to set named fields, optionally flattening them into the
page; and `create` to lay out text in the standard fonts and images on new
pages. Pages you ask to render are saved as `page-<n>.<format>` in the output
directory. Encryption, digital signatures and JavaScript are not supported: a
protected PDF is refused with its reason.

The `image_edit` tool covers `identify`, `convert`, `resize`, `crop`, `rotate`,
`composite`, `montage` and `strip`. Sizes and offsets are pixels; `fit` chooses
how a resize keeps the aspect ratio. Its output is attached for you to look
at where this model reads images.

Both tools refuse paths outside the workspaces unless the user granted the
folder. When a PDF is too large to read as a document, render the pages you
need as images and read those; when an image is too large to attach, resize it
first.
