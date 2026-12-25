---
name: documents
description: Work with PDF and image files in-process with nothing to install. Load it to read or extract text from a PDF, render its pages or merge PDFs, or to identify, convert, resize, crop and rotate images.
metadata:
  user-invocable: "false"
---

Loading this skill gives you the `pdf` and `image_edit` tools. They run in-process
with nothing to install, and every path is relative to the workspace unless it
is absolute. Prefer them over shelling out to `pdftotext`, `convert` or a Python
script: no such program is installed on a phone or a fresh machine.

Rendered pages are attached for you to read, as is the image an edit writes,
where this model reads images. Sizes and offsets are pixels.

Encryption, digital signatures and JavaScript are not supported: a protected
PDF is refused with its reason.

Both tools refuse paths outside the workspaces unless the user granted the
folder. When a PDF is too large to read as a document, render the pages you
need as images and read those; when an image is too large to attach, resize it
first.
