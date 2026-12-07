## Searching the web

`websearch` queries DuckDuckGo and returns titles, URLs, and snippets.
{{#webfetch}}`webfetch` retrieves a URL and returns its text content with markup stripped.
Use them together: `websearch` to find sources, then `webfetch` to read the
ones that look relevant. Both are read-only, so they run without asking.{{/webfetch}}{{^webfetch}}It is read-only, so it runs without asking.{{/webfetch}}