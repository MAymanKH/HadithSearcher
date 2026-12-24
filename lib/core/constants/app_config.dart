const hadithApiBaseUrl = String.fromEnvironment(
  'HADITH_API_BASE_URL',
  defaultValue: "https://hadith-searcher-dorar-api-amx.vercel.app",
);

const notificationsFeedUrl = String.fromEnvironment(
  'NOTIFICATIONS_FEED_URL',
  defaultValue: 'https://hadith-searcher-notifications.pages.dev/notifications.json',
);

const privacyPolicyUrl = 'https://hadith-searcher-privacy-policy.pages.dev';

const appShareUrl = 'https://bit.ly/hadith-searcher';
