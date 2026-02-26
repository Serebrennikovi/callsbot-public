# Review Questions: CLB-T007

**Generated:** 2026-02-25
**Review type:** review_v2 (bug hunting — security, SDK correctness, error handling, production readiness)
**Scope:**
- `app/javascript/entrypoints/room.js`
- `app/javascript/components/RoomApp.jsx`
- `app/javascript/components/GuestJoinForm.jsx`
- `app/javascript/components/VideoRoom.jsx`
- `app/javascript/components/CustomControlBar.jsx`
- `app/javascript/components/ErrorDisplay.jsx`
- `app/javascript/components/ErrorBoundary.jsx`
- `app/views/rooms/show.html.erb`
- `app/controllers/rooms_controller.rb`
- `app/controllers/api/rooms_controller.rb`

---

## Questions

### room.js

- Q1: room.js:14-50 — There's an inline `ErrorDisplay` component defined. This duplicates logic with `ErrorDisplay.jsx`. If `ErrorDisplay.jsx` changes (e.g., styling, structure), will the inline fallback match? Could this divergence confuse users?

- Q2: room.js:75 — After unmount error, we force `container.innerHTML = ''`. This clears ALL content. If there's non-React content in the container (data attributes, etc.), will this cause issues? Does the container have ONLY React content at this point?

- Q3: room.js:103 — Guard checks `container.dataset.initialized === 'true' && currentRoot !== null`. The comment says "Turbo cache resurrection". If Turbo cache contains `initialized='true'` but `currentRoot=null`, we skip the guard and proceed. Does `cleanupPreviousRoot()` at line 109 handle this case correctly? Will it clear the stale `initialized` flag?

- Q4: room.js:122-129 — We check for missing data attributes AFTER calling `createRoot(container)`. If `roomName` is missing, we render `ErrorDisplay` but still have a valid React root. If user navigates away immediately after, will `currentRoot.unmount()` be called properly, or does the error path skip cleanup?

- Q5: room.js:156-171 — Fallback error rendering uses `textContent` and `createElement` to avoid XSS. But the inline `ErrorDisplay` component at line 14-50 uses JSX with string interpolation `{message}`. If `message` comes from `error.message` (user-controlled via SDK), is there an XSS risk? Does React escape this automatically?

- Q6: room.js:187 — We register `turbo:before-render` event listener to call `cleanupPreviousRoot`. If `cleanupPreviousRoot()` throws an error (e.g., unmount fails), will Turbo navigation be blocked? Will the error propagate to Turbo's event handler?

### RoomApp.jsx

- Q7: RoomApp.jsx:32-40 — We call `fetch(tokenUrl, ...)` with a 30-second timeout. If the Rails server returns HTTP 500 with a large HTML error page (not JSON), will `response.json()` at line 63 hang or fail fast? Is there a timeout for JSON parsing itself?

- Q8: RoomApp.jsx:46-61 — We parse error response JSON with `await response.json()`. If JSON parsing fails (malformed response), we catch the error and try `response.text()`. But we already consumed the response body in the first `.json()` call. Can we read the body twice? Will `.text()` return empty string or throw?

- Q9: RoomApp.jsx:75-76 — We catch all errors and extract `err?.message`. If `err` is a string (e.g., thrown as `throw "some error"`), what will `err?.message` return? Will it be undefined, causing "Failed to connect to room" to be shown?

- Q10: RoomApp.jsx:89 — We extract error message as `err?.message || String(err) || 'An error occurred during the call'`. If SDK throws a non-Error object (e.g., `{ code: 123 }`), will `String(err)` produce useful output or `[object Object]`?

- Q11: RoomApp.jsx:179 — We render `VideoRoom` only if `status === 'connected' || status === 'reconnecting'`. But we also check `&& token`. If token somehow becomes null during reconnecting state (race condition), will we render nothing (blank screen)?

### GuestJoinForm.jsx

- Q12: GuestJoinForm.jsx:23 — Regex allows Cyrillic (`а-яА-ЯёЁ`). Does this match the backend validation in `api/rooms_controller.rb:15`? The controller uses `\p{L}` which includes ALL Unicode letters. Could an attacker send Zalgo text or other Unicode exploits that pass client validation but break server-side?

- Q13: GuestJoinForm.jsx:46 — We call `await onJoin(trimmedName)`. If `onJoin` throws an error (rejected promise), will the `catch` block at line 47 execute? The comment says "Error handling is managed by RoomApp". But if RoomApp's handler fails silently, will the form stay in "submitting" state forever?

- Q14: GuestJoinForm.jsx:54 — We always call `setIsSubmitting(false)` in finally block. The comment says "React 18+ will warn if setState is called on unmounted component". If component unmounts during `onJoin` (e.g., user closes tab), will this cause a memory leak or just a warning?

- Q15: GuestJoinForm.jsx:86 — Input has `maxLength={30}` attribute. This prevents typing beyond 30 chars. But what if user pastes 100 characters? Will the browser truncate, or will the paste succeed and trigger validation error?

### VideoRoom.jsx

- Q16: VideoRoom.jsx:16-24 — We reset `connectionTimeout` when participants load. If participants array is `null` (not undefined, not empty array), will the condition `participants && participants.length > 0` pass? Can LiveKit SDK return null instead of empty array?

- Q17: VideoRoom.jsx:26-32 — We set 10-second timeout for connection. If the timeout fires and sets `connectionTimeout=true`, then participants load 1ms later, will the error UI still show briefly? Is there a race condition between timeout callback and `useEffect` dependency update?

- Q18: VideoRoom.jsx:98 — We pass `onReconnected` to `onConnected` prop of `LiveKitRoom`. According to SDK docs, is `onConnected` fired ONLY on initial connection, or also on REconnection? If only initial, will our reconnection state machine break?

- Q19: VideoRoom.jsx:109 — We pass `onDisconnected` prop to `CustomControlBar`. If `CustomControlBar` calls it during disconnect timeout, and then LiveKit SDK also fires `onDisconnected` callback, will `handleDisconnected` be called twice? Is it idempotent?

- Q20: VideoRoom.jsx:76-83 — We render `GridLayout` with `safeParticipants.map()`. If a participant disconnects mid-render (React 18 concurrent mode), could we get a stale participant object that causes `ParticipantTile` to crash? Does LiveKit SDK guarantee participant objects remain valid until render completes?

### CustomControlBar.jsx

- Q21: CustomControlBar.jsx:20-25 — We use `Promise.race` with 5-second timeout for `room.disconnect()`. If the disconnect times out, we catch the error and call `onDisconnected()`. But does the LiveKit SDK room object remain in a valid state, or is it now corrupted? Can the user join another room after this timeout?

- Q22: CustomControlBar.jsx:8-9 — We use `useTrackToggle` hook with `source: Track.Source.Microphone` and `Track.Source.Camera`. Are these enum values defined in `livekit-client` package or `@livekit/components-react`? If we imported `Track` from the wrong package, will this cause runtime error?

- Q23: CustomControlBar.jsx:31-33 — We call `onDisconnected()` if timeout occurs. But `onDisconnected` is marked as optional in prop types (no validation). If parent component forgets to pass it, will we get `TypeError: onDisconnected is not a function`?

- Q24: CustomControlBar.jsx:13 — We check `if (isLeaving) return;` to prevent double-click. But we set `isLeaving=true` AFTER the check. If two clicks happen within 1ms (before `setIsLeaving` applies), will both calls pass the guard?

- Q25: CustomControlBar.jsx:50-68 — We show different icons for muted/unmuted state. If `micEnabled` is undefined (not true/false), which icon will be shown? Will we render the "muted" icon (falsy check) or crash?

### ErrorDisplay.jsx

- Q26: ErrorDisplay.jsx:23 — We render `{message}` directly in JSX. If `message` contains HTML tags (e.g., from backend error `<script>alert(1)</script>`), will React escape it automatically, or is there an XSS risk?

- Q27: ErrorDisplay.jsx:25 — We call `onRetry()` when button is clicked. If parent component doesn't pass `onRetry` (optional prop), will we get `TypeError: onRetry is not a function`? Should we add a null check?

### ErrorBoundary.jsx

- Q28: ErrorBoundary.jsx:19-21 — We call `window.location.reload()` on error. This will lose all client state (form data, navigation history). Is this acceptable UX? Should we try to recover the error first (e.g., unmount/remount component tree)?

- Q29: ErrorBoundary.jsx:52-54 — We render `{this.state.error.toString()}` in a `<pre>` tag. If `error.toString()` returns a huge stack trace (10KB+), will this crash the browser or cause performance issues?

### show.html.erb

- Q30: show.html.erb:6 — We add `<meta name="turbo-visit-control" content="reload">` to disable Turbo for room page. This forces full page reload on navigation. Does this break browser back button UX? If user clicks back, will they lose position in previous page?

- Q31: show.html.erb:19-21 — We pass `@room.room_name`, `@ws_url`, `@token_url` as data attributes. If any of these contain quotes or special HTML chars (e.g., room_name with `"`), will ERB escape them correctly? Could there be an attribute injection attack?

- Q32: show.html.erb:24 — We use `defer: true` on JavaScript include tag. This means script executes AFTER DOMContentLoaded. But room.js registers event listener for `DOMContentLoaded` at line 177. Will the event have already fired by the time the script loads, causing initialization to never happen?

### rooms_controller.rb

- Q33: rooms_controller.rb:48-53 — We check if asset exists by calling `Rails.application.assets&.find_asset("room")` OR checking filesystem with `File.exist?` OR using `Dir.glob`. If all three checks fail in production (assets not precompiled), we raise `LivekitService::Error`. But this exception is caught at line 74 and rendered as 503 Service Unavailable. Should this be 500 Internal Server Error instead, since it's a deployment issue, not LiveKit downtime?

- Q34: rooms_controller.rb:58 — We call `ENV["LIVEKIT_WS_URL"]&.strip`. If the ENV var contains tab characters or newlines (malformed .env file), will `.strip` remove them? Or does it only remove leading/trailing spaces?

- Q35: rooms_controller.rb:66-69 — We validate WS URL format with `URI.parse`. If the URL is `ws://localhost:7880` (valid WebSocket URL), will `uri.is_a?(URI::WS)` return true? Or do we need the explicit `@ws_url.start_with?` check because `URI.parse` doesn't recognize ws:// scheme?

- Q36: rooms_controller.rb:76-81 — We render an error HTML using `helpers.content_tag`. This renders inline HTML without a layout. But at line 81, we pass `layout: true`. Will Rails render the layout twice (once for content_tag wrapper, once for layout param)?

- Q37: rooms_controller.rb:15-16 — We call `LivekitService.instance.create_room(room_name, empty_timeout: 300)`. If LiveKit is down, this will raise an exception at line 17. We set `livekit_room_created = true` at line 16. But if an exception is raised at line 15 (inside create_room), will line 16 execute? Could `livekit_room_created` still be false when we expected it to be true?

### api/rooms_controller.rb

- Q38: api/rooms_controller.rb:46 — We call `livekit.create_room(room.room_name, empty_timeout: 300)` inside a transaction with SELECT FOR UPDATE lock. If this RPC call takes 5 seconds (timeout), will we hold the database row lock for the entire duration? Could this cause lock contention and block other token requests?

- Q39: api/rooms_controller.rb:53-57 — We check `ENV["LIVEKIT_WS_URL"]` is present and return 503 if not. But in `rooms_controller.rb:58`, we ALSO strip whitespace with `.strip`. Should we add `.strip` here too for consistency?

- Q40: api/rooms_controller.rb:64-84 — We rescue `LivekitService::Error` and `Faraday::Error` separately, then provide specific error messages based on error type. If LiveKit SDK raises a different exception (e.g., `StandardError` from timeout), will it bubble up as 500 Internal Server Error? Should we rescue StandardError as well?

- Q41: api/rooms_controller.rb:119-132 — We compare API key using `ActiveSupport::SecurityUtils.secure_compare`. If `api_key` is nil (header not present), what will `api_key.to_s` return? Will secure_compare get an empty string, causing timing attack vulnerability?

- Q42: api/rooms_controller.rb:98-101 — We call `room.end!` which returns false if room was already ended. If the method raises an exception (e.g., database error), will we skip the LiveKit cleanup at line 105? Should we rescue and clean up anyway?

### Cross-file

- Q43: RoomApp.jsx:32 + api/rooms_controller.rb:46 — RoomApp sends POST request with 30-second timeout. Api::RoomsController calls LiveKit with SELECT FOR UPDATE lock, which has 5-second timeout in LivekitService. If LiveKit times out after 5s, will the database transaction rollback, but the Rails response still take 30s to send? Could this cause client to show error after 30s even though Rails already failed at 5s?

- Q44: room.js:4 + package.json:17 — We import `@livekit/components-styles` CSS. Package.json shows version `^1.0.0`. Is this compatible with `@livekit/components-react: ^2.0.0` (major version mismatch)? Could CSS styles be incompatible with React components?

- Q45: CustomControlBar.jsx:4 + sdk_reference.md:159 — We import `Track` from `livekit-client`. SDK reference shows `Track.Source.Microphone` and `Track.Source.Camera`. Are these stable enum values, or could they change in livekit-client v2.x patch versions?

- Q46: application_controller.rb:16 + api/rooms_controller.rb:9 — ApplicationController sets `same_site: :strict` on session cookies. Api::RoomsController uses `protect_from_forgery with: :null_session`. If a cross-origin request hits the token endpoint, will SameSite=Strict block the cookie, causing null_session to activate? Or does CORS need to be configured separately?

- Q47: show.html.erb:22 + routes.rb:14 — View passes `data-token-url="<%= token_api_room_path(@room.room_name) %>"`. Routes define `post :token` as a member route. If room_name contains a slash (e.g., `room_abc/def`), will the URL be encoded correctly? Could this cause 404?

### Production

- Q48: Dockerfile:34 — Node.js version is `20.18.1`. Package.json requires `esbuild: ^0.19.0`. Is esbuild 0.19 compatible with Node 20.18.1? According to esbuild docs, what is the minimum Node version for 0.19.x?

- Q49: Dockerfile:48 — We run `npm ci` with package-lock.json. If package-lock.json is out of sync with package.json (developer forgot to run `npm install` locally), will the build fail or silently install wrong versions?

- Q50: Dockerfile:55 — We run `rm -rf app/assets/builds/*` before assets:precompile. If a developer manually placed a file in builds/ (e.g., vendor.js), will it be deleted? Should we warn about this in comments?

- Q51: Dockerfile:61 — We precompile assets with `SECRET_KEY_BASE_DUMMY=1`. If esbuild build fails (syntax error in JSX), will the Docker build fail, or will it continue and create a broken image?

- Q52: Gemfile:25 + Dockerfile:base — Gemfile specifies `livekit-server-sdk ~> 0.9`. Dockerfile base image uses Ruby 3.2.10. According to livekit-server-sdk docs (sdk_reference.md:12), minimum Ruby version is >= 2.6.0. Are there known compatibility issues with Ruby 3.2.x and this gem?

- Q53: package.json:5 — Build script uses `--minify` flag. If minification fails (invalid syntax in output), will the build script exit with error code, or will it create broken JS files that cause runtime errors?

- Q54: schema.rb:24 — Rooms table has unique index on `room_name`. If two requests try to create the same room_name simultaneously (race condition in RoomsController.create), will one fail with UniqueViolation? How does the error manifest to the user?

- Q55: routes.rb:8 + show.html.erb:21 — Routes use `:room_name` as param. View passes room_name with special chars (e.g., underscores). If room_name contains URL-unsafe characters (e.g., `%`, `#`), will Rails routing handle this correctly, or could there be a path traversal vulnerability?

---

## Summary

**Total questions:** 55

**Focus areas (review_v2 — bug hunting):**
- **Security:** Q5, Q12, Q26, Q31, Q41, Q46, Q47, Q55 (XSS, Unicode exploits, timing attacks, CSRF, attribute injection)
- **SDK correctness:** Q16, Q18, Q20, Q22, Q45 (LiveKit API usage, return types, enum stability)
- **Error handling:** Q6, Q7, Q8, Q9, Q10, Q13, Q23, Q27, Q40, Q42 (uncaught exceptions, missing null checks, error propagation)
- **Production readiness:** Q33, Q34, Q35, Q48, Q49, Q51, Q52, Q53, Q54 (deployment failures, ENV validation, build errors, database constraints)
- **Race conditions:** Q3, Q11, Q17, Q19, Q24, Q38, Q43 (state management, double-click, timeout races, DB locks)
- **Memory leaks:** Q2, Q4, Q14, Q21 (React cleanup, component unmount, SDK state corruption)
- **UX edge cases:** Q15, Q25, Q28, Q30, Q32, Q36 (browser behavior, error recovery, navigation)

All questions target concrete lines of code and require verification of actual behavior, not abstract design discussion.
