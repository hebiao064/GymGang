# Account, sync and Moments server

English | [简体中文](README.zh-CN.md)

Handles Apple and Google sign-in, cloud backup, multi-device sync and Moments, the social feed. It runs directly on Node 24.2 or later with no dependencies to install. Data lives in one SQLite file and an image folder.

## Try it locally

```sh
cd Server
npm run dev        # http://localhost:8787, with a "Developer sign-in" that skips verification
```

Then run the app from Xcode (debug builds connect to this machine by default) and open Profile → Account & sync → Developer sign-in.

## Deploy

1. **Apple**: on developer.apple.com, enable Sign in with Apple for your App ID. Under Keys, create a key with Sign in with Apple checked and download the `.p8` file.
2. **Google** (optional): in Google Cloud Console, create an OAuth client of type iOS and enter the app's Bundle ID.
3. Copy `.env.example` to `.env` and fill it in, following the notes below.
4. Get a cloud host and a domain, then run `npm start`, or use Docker:
   ```sh
   docker build -t gymgang-server .
   docker run -d --restart unless-stopped --env-file .env -v gymgang-data:/data -v /path/to/AuthKey.p8:/key.p8:ro \
     -e DATA_DIR=/data -e APPLE_PRIVATE_KEY_FILE=/key.p8 -p 127.0.0.1:8787:8787 gymgang-server
   ```
5. Put an HTTPS reverse proxy in front and set `TRUST_PROXY=1`. With Caddy it takes a few lines:
   ```
   api.example.com {
     reverse_proxy 127.0.0.1:8787
   }
   ```
6. For the app, enter `server` (such as `https://api.example.com`) and `googleClientID` in `Config/local.json`, run `python3 Config/generate_project.py`, then rebuild.

The server also hosts the privacy policy, terms and a support page at `/privacy`, `/terms` and `/support`, which the app links to. Edit the text in `src/pages.ts` to match how you run the service. Shared workouts (`/w/…`) and friend invites (`/u/…`) are also web pages here that open without signing in, so your friends must be able to reach the domain.

The public feed is open to anyone who signs in. Before you go live, read "Moderating Moments" below and fill in `CONTACT`.

Run only one server process. Do not point several instances at the same data folder.

When upgrading, keep your existing data directory or Docker volume. The server opens the existing database under its original name. New installations use `gymgang.db`.

### One-command deployment to Azure

```sh
az login
Server/deploy/azure.sh NAME GOOGLE_CLIENT_ID CONTACT westus2 APP_BUNDLE_ID
```

This creates an Ubuntu server (2 cores, 4 GB of memory, 64 GB disk) and a backup storage account, then installs Node, Caddy and an HTTPS certificate. The address is `https://NAME.westus2.cloudapp.azure.com`. At December 2026 list prices it costs about $40 a month. For about $13, put `SIZE=Standard_B2ats_v2 DISK_GB=32 DISK_SKU=StandardSSD_LRS STORE_SKU=Standard_LRS` in front.

- The last argument is the bundle ID of your released app, such as `com.example.app`. If it is wrong or missing, every Sign in with Apple attempt fails, so a first install stops right away without it. To offer Google sign-in only, put `-` and remove the Apple button from the app.
- The server runs the code on the `main` branch on GitHub. To update, push and run the same command again with the same arguments. If you leave out the Google client ID, contact or bundle ID, the server keeps its current value; put `-` to remove one. The update stops if neither sign-in method is left.
- Only ports 80 and 443 are open. There is no SSH; use `az vm run-command` for maintenance.
- A backup runs daily and is synced to the storage account, which keeps another copy in a second region. Backups are kept for 21 days and can be recovered for 7 days after deletion.
- To delete everything, run `az group delete -n gymgang`. **This deletes the backups too.**

On an Ubuntu 24.04 server from another provider, run `DOMAIN=your.domain APPLE=app-bundle-id GOOGLE=client-id CONTACT=contact deploy/setup.sh` as root. You then need to sync `/var/backups/gymgang` elsewhere yourself.

### Before you update, and going back

A new version may upgrade the database when it starts. **An older version cannot open an upgraded database**, so always back up first and check that a new file is there:

```sh
systemctl start gymgang-backup && ls -l /var/backups/gymgang/db | tail -1
```

`setup.sh` does this for you before it replaces the code, and stops if the backup fails.

The steps for going back are always the same: stop the server (`systemctl stop gymgang`), make another backup, run the matching statements below against `gymgang.db` as the `gymgang` user, then check out the older code and start the server. This uses the `sqlite3` command, which you may need to install.

**Version 4 to 3.** Version 4 lets friends see workout templates, in three new tables. Keep `hidden_routines`: it records what people turned off, and the older version ignores it. Without it, those templates would be shown to friends again after the next upgrade. The app uploads templates again by itself after upgrading. Favorites are lost, and copies that friends saved are not affected:

```sql
BEGIN IMMEDIATE;
DROP TABLE favorite_routines;
DROP TABLE shared_routines;
PRAGMA user_version = 3;
COMMIT;
```

**Version 3 to 2.** Version 3 adds Moments. If the database is already at version 4, run the statements above first, then these:

```sql
BEGIN IMMEDIATE;
DROP TABLE reports;
DROP TABLE notices;
DROP TABLE comments;
DROP TABLE likes;
DROP TABLE post_photos;
DROP TABLE deleted_posts;
DROP TABLE posts;
DROP TABLE blocks;
DROP TABLE mutes;
DROP TABLE friend_requests;
DROP TABLE friends;
DROP TABLE profiles;
PRAGMA user_version = 2;
COMMIT;
```

Everything in Moments is lost. Neither step affects accounts or training data, and you can upgrade again later.

### Settings in `.env`

| Name | Meaning |
|---|---|
| `APPLE_AUDIENCES` | Bundle ID of the app that may sign in. Must match the app exactly |
| `GOOGLE_AUDIENCES` | iOS client ID from Google Cloud. Leave empty to turn off Google sign-in |
| `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY_FILE` | Used to revoke Apple authorization when a user deletes their account. Required for the App Store |
| `DATA_DIR` | Data folder. Keep it on a disk that is backed up |
| `TRUST_PROXY` | Set to `1` behind a reverse proxy such as Caddy or Nginx, otherwise leave empty |
| `CONTACT` | Email address or URL shown on the privacy policy, terms and support pages |
| `MAX_USER_MB` | Storage limit per user, in MB |
| `BACKUP_DAYS` | How many days to keep backups, 30 by default |

Never commit `.env` or the `.p8` private key.

## Backups

```sh
npm run backup -- /another/disk/backups
```

This also works while the server is running. Each run adds one database file under `db`. Each image is stored only once under `blobs`, and takes no extra space if the backup is on the same disk as the data. Database files older than `BACKUP_DAYS` are deleted, together with images that no remaining database uses.

Words you added yourself, blocked or allowed (see below), are not in the backup. Schedule it daily and sync the whole folder to another machine. This is the only server copy of your users' data. If it is lost, all that remains is what each person has on their phone.

To restore, stop the server, copy one file from `db` into an empty data folder and name it `gymgang.db`, copy `blobs` next to it, and start the server again. Images that database does not use are removed at startup. Every backup carries a new ID, so at the next sync each phone notices that the cloud was restored. It uploads whatever is newer than the backup and does not overwrite the phone with older content.

## Data rules

- Content is stored on the server unencrypted, so **anyone who can log in to the server can read it**. Restrict access and encrypt the disk.
- Progress photos are uploaded only if the user turns them on. Turning them off deletes them from the cloud immediately.
- Since 0.9.0 the app has no diet, cycle or coaching features and no longer uploads those kinds. What older versions uploaded (`food`, `foodLog`, `water`, `fasting`, `cycle`, `client`) is kept, still syncs to phones that sign in, and is deleted with the account. The server must keep accepting these kinds so that older apps go on working. Cycle and client records are accepted only if the user turned them on, and turning them off deletes them immediately.
- The app does not upload workouts or weight read from Apple Health, and never uploads heart rate or calories.
- The app posts a workout only when someone taps Finish & share. Older versions could post on their own when someone left without choosing, using `delay` to publish a little later; the server still supports that.
- Posts are shown only to the audience the author picks: everyone, friends, some friends, all friends except some, or only themselves. Anyone with the link can read the text and workout summary of a public post without signing in. Photos and the list of sets always need a signed-in account.
- A workout card keeps the workout name, number of sets, duration, total weight and main lift, plus the details in `exercises`: every exercise in order with its name, equipment and tracking mode, and the weight in kilograms, reps, time and distance of each completed set, with warm-up sets marked. Exercises done as a superset share a small number in `superset`; when it is 0 or missing, or only one exercise has that number, it is not a superset. Whoever can see the post can see the details. Every other field is dropped, so notes, body weight, heart rate and location cannot get in. The app leaves body weight out of the total and sends only the added weight for bodyweight exercises, so body weight cannot be worked out from pull-ups. The app removes the location from photos before uploading. The server does not check this.
- Details hold up to 50 exercises, 100 sets per exercise, 500 sets in total and 64 KB. They are returned only when a single post is opened. Notices and the web pages get the summary; notices add `hasExercises` when there is more to open. Feeds and profiles also get `moves`, worked out from the details when read: the name, equipment, tracking mode, superset number, and number of working and warm-up sets of the first 12 exercises, without weights, reps, time or distance. Each one also has `bars`, the heights of the small columns on the card: a whole number from 1 to 100 per set, warm-ups first, relative to the heaviest set of the workout. The app works out the same heights for its preview, and both are tested against `test/bars.json`. `moveCount` is how many exercises there are in all. Posts from older app versions have no details and none are added later. Editing a post with a card that has no details keeps the ones it already had.
- A post that others have liked or commented on cannot be changed from friends-only to public, because their words would become public too.
- Once someone signs in, their current friends can see their workout templates by default. They can turn off one template or all of them in the app; the server then deletes what it had and refuses later uploads. Templates also disappear as soon as either person blocks or removes the other, or the owner hides their posts from that friend. They never appear without signing in, on the public feed or on the web pages.
- A template keeps only its name, its exercises (custom ones with their name, muscles, equipment and tracking mode), and the sets, reps, weights in kilograms, time, distance and rest, set by set when the sets differ (`each`). Notes and pictures are dropped even if a client sends them. Each person can have up to 100 templates with up to 50 exercises each, and 200 favorites. A favorite is removed once it can no longer be seen; a copy that a friend saved stays with them.
- Deleted posts disappear immediately and their photos are cleaned up a day later. The ID is kept, so that a phone with an old draft cannot post it again.
- People no longer see posts and comments they have reported.
- Audio from voice logging never reaches the server. Apple's speech recognition handles it, on the device when supported. If a user picks Claude or GPT to understand requests, the app calls Anthropic or OpenAI directly with the user's own key; neither the text nor the key reaches this server.
- A workout in progress is backed up about once a minute as a separate draft. The draft is deleted when the workout is finished or discarded.
- Deleting an account removes all of its data immediately. Apple authorization is then revoked in the background, with hourly retries on failure. Backups still contain the old data until they expire, so do not set `BACKUP_DAYS` longer than the period you promise your users (30 days in the bundled privacy policy). If synced copies are kept longer elsewhere, count that time too.
- Logs contain only the request path, status code and duration.

## Moderating Moments

- **Blocked words**: all text that others can see is checked before it is posted: posts, exercise names, comments, names, and the names of shared templates and their exercises. Sexual content, hate, threats, gambling and the sale of illegal goods are refused even between friends. Insults and advertising are refused only in public posts, the comments under them, and names. Text only its author can see is not checked. Everything is compared on this server and sent to nobody. Photos are not checked and rely on reports.
- **Changing the list**: the built-in list was written for this project. It is stored encoded in `src/words.dat`, so that it does not double as a guide to getting around it. Run `node src/words.ts > words.txt` to unpack it and `node src/words.ts words.txt` to save your changes, then `npm test`, which also checks that nothing the app itself says is refused. To add words on your own server only, use `block` and `allow` below. They write to `blocked-words.txt` and `allowed-words.txt` in the data folder, one per line; you can also edit those files directly. Changes apply immediately.
- **Reports**: a public post is hidden automatically once 3 different people have reported it, until you deal with it. **The server does not notify you, so check every day.** Reports that have waited for more than a day are marked. The output is in Chinese:

```sh
node src/moderate.ts                      # list open reports, longest waiting first
node src/moderate.ts show <id>            # full text and reports of a post, comment or user, with a link to any pictures
node src/moderate.ts hide <post>          # hide a post; restore brings it back
node src/moderate.ts delete <id>          # delete a post or comment
node src/moderate.ts ban <user>           # no more posting, renaming or adding friends, and nobody sees what they posted; unban brings it all back
node src/moderate.ts clear-name <user>    # replace the name with an ID; clear-avatar removes the picture
node src/moderate.ts done <id>            # reviewed, nothing to do
node src/moderate.ts block <word>         # add a blocked word; allow adds one that should not be blocked
node src/moderate.ts try <text>           # see whether a text could be posted
```

You can run it while the server is running. It uses the same `DATA_DIR`. With Docker, put `docker exec <container>` in front. On a server set up by the deploy script, run it in `/opt/gymgang/Server` with `sudo -u gymgang DATA_DIR=/var/lib/gymgang` in front. If you used `deploy/azure.sh`, you can run it from your own computer, with the same `NAME` as when you installed it:

```sh
deploy/moderate.sh NAME show <id>
```

The link to pictures is random, stops working after an hour, and shows only the photos of that post or the picture of that person. Do not pass it on. From your own computer you get the full address; otherwise put your server's address in front.

## API

Everything except sign-in and the web pages needs `Authorization: Bearer <token>`. Errors are returned as `{"error":{"code":"…"}}`. When text is refused, `code` is `blocked_words` and `kind` says why: `sexual`, `hate`, `threat`, `illegal`, `abuse`, `ads`, or `other` for words you added.

| Endpoint | Purpose |
|---|---|
| `POST /v1/auth/challenge` | Get a one-time random value to use as the identity token's nonce |
| `POST /v1/auth/apple`, `/google` | Sign in with an identity token, returns a session token |
| `GET /v1/me`, `DELETE /v1/me` | Account info, delete account |
| `POST`, `DELETE /v1/me/identities/{apple,google}` | Link or unlink a sign-in method |
| `PUT /v1/me/optional` | Choose which sensitive categories may be uploaded |
| `POST /v1/signout` | Sign out. With `everywhere` set to true, signs out all devices |
| `GET /v1/sync?since=<cursor>`, `POST /v1/sync` | Pull and write records. The rules are in `src/sync.ts` |
| `/v1/moments/…` | Moments: profile, public and friends feeds, posts, likes, comments, notices, friends and reports. The top of `src/moments.ts` defines who can see what |
| `GET /v1/moments/routines`, `GET /v1/moments/people/{user}/routines[/{template}]` | Friends' workout templates: from all friends, from one person, or a single one. The rules are in `src/routines.ts` |
| `GET`, `PUT /v1/moments/routines/mine` | Which of your templates friends can see and which are off; `{"on": false}` turns all of them off |
| `PUT`, `DELETE /v1/moments/routines/{template}` | Upload, update or delete one of your own templates. `{"on": false}` turns this one off and refuses later uploads until `{"on": true}` |
| `GET /v1/moments/routines/favorites`, `PUT`, `DELETE /v1/moments/people/{user}/routines/{template}/favorite` | Favorite templates from friends |
| `GET /`, `/w/{post}`, `/u/{code}` | Web pages that need no sign-in: introduction, public workouts, friend invites |
| `PUT /v1/blobs/{sha256}?kind=<category>`, `GET /v1/blobs/{sha256}`, `POST /v1/blobs/missing` | Images |

## Tests

```sh
npm install && npm run check && npm test
```

The app's sync tests can also run against a real server: start `npm run dev`, set the environment variable `TEST_RUNNER_GYMGANG_SERVER=http://localhost:8787` for the test process, and run `SyncTests` and `SignedOutRestoreTests`.
