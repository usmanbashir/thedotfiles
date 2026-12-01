# This machine

## Browser

- Two browser tools work here. The Playwright plugin (`mcp__plugin_playwright_playwright__*`) opens, reads, clicks, fills and screenshots pages. Chrome DevTools (`mcp__plugin_chrome-devtools-mcp_chrome-devtools__*`) records performance traces, runs Lighthouse audits and takes memory snapshots.
- Both run a clean, headless Chrome for Testing with a fresh profile every session. Nothing is signed in. Don't sign in to anything.
- Playwright blocks `file://` URLs on purpose. To view a local HTML file, serve its folder in the background with `python3 -u -m http.server 0 --bind 127.0.0.1 --directory <dir>` (without `-u` the address never prints) and open the address it prints.
- Don't look for a browser binary or write your own Playwright or Puppeteer script to browse. A project's own test suite, such as `npx playwright test`, is fine. If a browser tool fails, report its error rather than working around it.
