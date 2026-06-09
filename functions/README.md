## Firebase Cloud Function: delete rooms 5 minutes after host leaves

This project uses Firebase Realtime Database as a signaling bus under:

- `/rooms/<roomId>/messages/*` (signaling messages)
- `/rooms/<roomId>/meta/*` (room state)

### Behavior

- When the **host starts / reconnects** a lobby, Godot writes:
  - `meta.closed = false`
  - `meta.closing_at = null`
- When the **host leaves** a lobby (disconnects), Godot writes:
  - `meta.closed = true`
  - `meta.closing_at = ServerValue.TIMESTAMP`

The scheduled Cloud Function `deleteClosedRooms` runs every minute and:
- deletes `/rooms/<roomId>` when `meta.closed == true` AND `meta.closing_at` is older than 5 minutes.

This gives the host a 5-minute grace window to reconnect and reopen the room.

### Deploy steps

1. Upgrade your Firebase project to **Blaze** (billing required for scheduled functions).
2. Install Firebase CLI:
   - `npm i -g firebase-tools`
   - `firebase login`
3. Initialize Firebase in your repo root (creates `firebase.json`, `.firebaserc`, etc.):
   - `firebase init functions`
   - Choose **JavaScript** (or TypeScript), Node 18+
4. Copy / merge this repo's `functions/index.js` and `functions/package.json` into the generated `functions/` folder (if Firebase init overwrote it).
5. Install dependencies:
   - `cd functions`
   - `npm install`
6. Deploy:
   - `firebase deploy --only functions`

### Notes

- The function uses the Admin SDK and bypasses RTDB security rules.
- Your RTDB rules should still restrict client read/write access as desired.


