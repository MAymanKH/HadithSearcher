# Remote notifications

Hadith Searcher polls a static JSON file hosted at `https://hadith-searcher-notifications.pages.dev/notifications.json`. Both Google Play and F-Droid builds run the same Android WorkManager and local notification code, with no push SDKs, device registration, or foreground services.

To test against another feed URL, pass `--dart-define=NOTIFICATIONS_FEED_URL=https://example.com/notifications.json` to `flutter run` or `flutter build`.

## Feed schema

The feed root is an object with a `notifications` array (the parser also accepts a bare JSON array).

```json
{
  "notifications": [
    {
      "id": 1,
      "category": "hadith",
      "title": "حديث اليوم",
      "body": "خيركم من تعلم القرآن وعلمه",
      "published_at": "2026-12-25T12:00:00+02:00",
      "expires_at": "2027-01-01T12:00:00+02:00",
      "action": "search"
    }
  ]
}
```

| Field | Required | Type | Notes |
| --- | --- | --- | --- |
| `id` | Yes | Positive integer | Unique, never reused. Persisted on the device to prevent duplicate alerts. |
| `category` | Yes | String | Dynamic. `hadith` routes to **Hadiths**, `update` routes to **Updates**, and any other value routes to **Others**. |
| `title` | Yes | String | Notification title. |
| `body` | Yes | String | Notification body. Used as the search query when `action` is `search`. |
| `published_at` | Yes | ISO-8601 string | Publication timestamp with timezone offset. Entries in the future stay hidden until this time. |
| `expires_at` | No | ISO-8601 string | Expiration timestamp with timezone offset. Expired entries are not delivered as system notifications, but still appear in Notification History. |
| `action` | No | String | One of `search`, `update`, `url`, or `none` (default). |
| `url` | Conditional | String (`http`/`https`) | Required when `action` is `url`. Invalid or missing URLs fall back to `none`. |
| `min_version` | No | Semver string | Minimum installed `versionName` (for example `3.0.8`) required to receive or display the entry. |
| `max_version` | No | Semver string | Maximum installed `versionName` (for example `3.1.0`) eligible to receive or display the entry. |

Malformed individual entries are skipped without affecting the rest of the feed.

## Delivery behavior

- **Polling schedule:** Android WorkManager runs `NotificationWorker` every 30 minutes with a 10-minute flex window so the OS can batch network wakeups, requiring network connectivity and battery-not-low. Transient failures retry once after a 5-minute backoff before waiting for the next cycle. Background runs skip if a check succeeded within the last 15 minutes or if system notification permission is revoked, and foreground checks run on app launch and resume with a 30-minute cooldown.
- **Caching:** Conditional HTTP requests (`If-None-Match` / `If-Modified-Since`) and a local `notifications_cache.json` file keep bandwidth low and keep Notification History readable offline. On `304 Not Modified`, the worker skips reading and parsing the cached file unless the cache has not been evaluated yet or a scheduled future entry has reached `published_at`.
- **Skipping historical entries:** Fresh installs, app updates, migration from older versions, and re-enabling notifications set a baseline timestamp to the current time so older entries are not blasted as system alerts.
- **Missed notifications:** Unexpired entries published after the baseline and not yet in the persisted delivered ID set are delivered to existing users. Multiple entries in the same channel are grouped under a summary notification.
- **Channels:** `hadiths`, `updates`, and `others` use default Android importance with standard sound and vibration, respecting system notification settings.
- **Disabling notifications:** Cancels WorkManager polling and stops foreground checks, while keeping Notification History accessible in Settings.
- **Actions:** `search` adds a "Search hadith" / "البحث عن الحديث" button in system notifications and archive cards, opening the Search tab and running a search with `body` while keeping saved filters. `update` adds a "Check for updates" / "التحقق من التحديثات" button and runs the app's update check. `url` adds an "Open link" / "فتح الرابط" button and opens the link externally. Tapping the notification itself triggers the same action (or opens Notification History for `none`).

## Publishing workflow

1. Open [`tools/notification_composer.html`](../tools/notification_composer.html) directly in a browser. No build step or server is needed. It automatically fetches the live `notifications.json` from `https://hadith-searcher-notifications.pages.dev/notifications.json` so existing entries are loaded and new IDs stay unique (or use **Import JSON** / **Paste JSON** when offline).
2. Add or edit entries. The composer fills in the next unused ID, sets `published_at` to now, and defaults `expires_at` to seven days later.
3. Click **Copy JSON** or **Export notifications.json** to grab the full formatted feed.
4. Publish `notifications.json` to `hadith-searcher-notifications.pages.dev` with `Content-Type: application/json`. Keep `Cache-Control` short (for example `public, max-age=300`) so clients see updates promptly while still benefiting from `ETag` revalidation.
