# Account and sync server

English | [简体中文](README.zh-CN.md)

Handles Apple and Google sign-in, cloud backup and multi-device sync. It runs directly on Node 24.2 or later with no dependencies to install. Data lives in one SQLite file and an image folder.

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

The server also hosts the privacy policy and terms at `/privacy` and `/terms`, which the app links to. Edit the text in `src/pages.ts` to match how you run the service.

Run only one server process. Do not point several instances at the same data folder.

When upgrading, keep your existing data directory or Docker volume. The server opens the existing database under its original name. New installations use `gymgang.db`.

### One-command deployment to Azure

```sh
az login
Server/deploy/azure.sh NAME GOOGLE_CLIENT_ID CONTACT
```

This creates an Ubuntu server (2 cores, 4 GB of memory, 64 GB disk) and a backup storage account, then installs Node, Caddy and an HTTPS certificate. The address is `https://NAME.westus2.cloudapp.azure.com`. At December 2026 list prices it costs about $40 a month. For about $13, put `SIZE=Standard_B2ats_v2 DISK_GB=32 DISK_SKU=StandardSSD_LRS STORE_SKU=Standard_LRS` in front.

- The server runs the code on the `main` branch on GitHub. To update, push and run the same command again with the same arguments. Any argument you leave out is cleared.
- Only ports 80 and 443 are open. There is no SSH; use `az vm run-command` for maintenance.
- A backup runs daily and is synced to the storage account, which keeps another copy in a second region. Backups are kept for 21 days and can be recovered for 7 days after deletion.
- To delete everything, run `az group delete -n gymgang`. **This deletes the backups too.**

On an Ubuntu 24.04 server from another provider, run `DOMAIN=your.domain GOOGLE=client-id deploy/setup.sh` as root. You then need to sync `/var/backups/gymgang` elsewhere yourself.

### Settings in `.env`

| Name | Meaning |
|---|---|
| `APPLE_AUDIENCES` | Bundle ID of the app that may sign in. Must match the app exactly |
| `GOOGLE_AUDIENCES` | iOS client ID from Google Cloud. Leave empty to turn off Google sign-in |
| `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY_FILE` | Used to revoke Apple authorization when a user deletes their account. Required for the App Store |
| `DATA_DIR` | Data folder. Keep it on a disk that is backed up |
| `TRUST_PROXY` | Set to `1` behind a reverse proxy such as Caddy or Nginx, otherwise leave empty |
| `CONTACT` | Email address or URL shown on the privacy policy page |
| `MAX_USER_MB` | Storage limit per user, in MB |
| `BACKUP_DAYS` | How many days to keep backups, 30 by default |

Never commit `.env` or the `.p8` private key.

## Backups

```sh
npm run backup -- /another/disk/backups
```

This also works while the server is running. Each run adds one database file under `db`. Each image is stored only once under `blobs`, and takes no extra space if the backup is on the same disk as the data. Database files older than `BACKUP_DAYS` are deleted, together with images that no remaining database uses.

Schedule it daily and sync the whole folder to another machine. This is the only server copy of your users' data. If it is lost, all that remains is what each person has on their phone.

To restore, stop the server, copy one file from `db` into an empty data folder and name it `gymgang.db`, copy `blobs` next to it, and start the server again. Images that database does not use are removed at startup. Every backup carries a new ID, so at the next sync each phone notices that the cloud was restored. It uploads whatever is newer than the backup and does not overwrite the phone with older content.

## Data rules

- Content is stored on the server unencrypted, so **anyone who can log in to the server can read it**. Restrict access and encrypt the disk.
- Progress photos, cycle tracking and coaching clients are uploaded only if the user turns them on. Turning them off deletes them from the cloud immediately.
- The app does not upload workouts or weight read from Apple Health, and never uploads heart rate or calories.
- Audio from voice logging never reaches the server. Apple's speech recognition handles it, on the device when supported. If a user picks Claude or GPT to understand requests, the app calls Anthropic or OpenAI directly with the user's own key; neither the text nor the key reaches this server.
- A workout in progress is backed up about once a minute as a separate draft. The draft is deleted when the workout is finished or discarded.
- Deleting an account removes all of its data immediately. Apple authorization is then revoked in the background, with hourly retries on failure. Backups still contain the old data until they expire, so do not set `BACKUP_DAYS` longer than the period you promise your users (30 days in the bundled privacy policy). If synced copies are kept longer elsewhere, count that time too.
- Logs contain only the request path, status code and duration.

## API

Everything except sign-in needs `Authorization: Bearer <token>`. Errors are returned as `{"error":{"code":"…"}}`.

| Endpoint | Purpose |
|---|---|
| `POST /v1/auth/challenge` | Get a one-time random value to use as the identity token's nonce |
| `POST /v1/auth/apple`, `/google` | Sign in with an identity token, returns a session token |
| `GET /v1/me`, `DELETE /v1/me` | Account info, delete account |
| `POST`, `DELETE /v1/me/identities/{apple,google}` | Link or unlink a sign-in method |
| `PUT /v1/me/optional` | Choose which sensitive categories may be uploaded |
| `POST /v1/signout` | Sign out. With `everywhere` set to true, signs out all devices |
| `GET /v1/sync?since=<cursor>`, `POST /v1/sync` | Pull and write records. The rules are in `src/sync.ts` |
| `PUT /v1/blobs/{sha256}?kind=<category>`, `GET /v1/blobs/{sha256}`, `POST /v1/blobs/missing` | Images |

## Tests

```sh
npm install && npm run check && npm test
```

The app's sync tests can also run against a real server: start `npm run dev`, set the environment variable `TEST_RUNNER_GYMGANG_SERVER=http://localhost:8787` for the test process, and run `SyncTests`.
