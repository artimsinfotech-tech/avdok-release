-- Release feed: a download link column for Android and iOS, beside the
-- existing macos_download_link / windows_download_link. Nullable, no default:
-- a release only fills the platforms it ships on. The mobile apps do not read
-- these yet (updates there go through the stores); the workspace edits them.
alter table public.downloads
  add column if not exists android_download_link text null,
  add column if not exists ios_download_link text null;
