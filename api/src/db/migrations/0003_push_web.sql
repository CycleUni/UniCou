-- Web push (FCM web): a browser or an installed PWA registers its FCM token like a phone does (SDD §14.2).
ALTER TABLE device_tokens DROP CONSTRAINT device_tokens_platform_check;
ALTER TABLE device_tokens ADD CONSTRAINT device_tokens_platform_check CHECK (platform IN ('ios', 'android', 'web'));
