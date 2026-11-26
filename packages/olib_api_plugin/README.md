# olib_api_plugin (Dart port)

Dart replacement for the private `olib-api-plugin` package that the upstream
Olib repositories (olib-mobile / OlibTauri) load from a private Git repo via
deploy key and never publish.

The public surface (`Book`, `User`, `ApiResponse`, `ZLibraryApi`,
`DownloadLimitReachedException`) mirrors what the app calls, so the app code
needs no changes.

The HTTP layer is ported from the same author's public, MIT-licensed
[zlib-mcp](https://github.com/shiyi-0x7f/zlib-mcp) client, which documents the
verified upstream contract:

| Endpoint | Status |
| --- | --- |
| `POST /eapi/user/login` (form: email, password) | ported from zlib-mcp |
| `POST /eapi/book/search` (form: message, `languages[]`, `extensions[]`, order, page, limit) | ported from zlib-mcp |
| `GET /eapi/book/{id}/{hash}/file` → `{file: {downloadLink}}` | ported from zlib-mcp |
| `GET /eapi/user/profile` → `{user: {downloads_today, downloads_limit}}` | ported from zlib-mcp |
| `GET /papi/comments/book/{id}/{offset}` | endpoint documented in the app's `book_comment.dart` |
| mostpopular / recent / similar / saved / downloads / add / delete | best-effort, following common eapi conventions |

Shared behaviors ported from zlib-mcp: remix cookie auth
(`siteLanguageV2=en; remix_userid=…; remix_userkey=…`), browser UA, explicit
`charset=UTF-8` on form posts, manual 3xx redirect detection (DiamWall
anti-bot → surfaced as `error: 'cf_blocked'`), HTML-body detection, and
quota-exhaustion text matching → `DownloadLimitReachedException`.

Not implemented: the registration flow (`sendCode` / `verifyCode`) — the
upstream app itself disables registration ("API 不支持").

The client is untested against a live upstream (no credentials available
here). Expect to iterate once you log in with a real account.
