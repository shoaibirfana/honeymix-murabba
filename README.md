# Honey Mix Murabba

Parcel, production, stock and money tracker for Honey Mix Murabba (Okara).

## Files

| File | What it is |
|---|---|
| `index.html`, `app.js` | The website |
| `config.js` | Your Supabase address and public key (fill this in) |
| `supabase/setup.sql` | Creates the online database, its rules and logins |
| `mockup.html` | The earlier click-through preview (not connected) |
| `schema.sql` | First draft of the tables (replaced by `supabase/setup.sql`) |

## Who can do what

| | Admin (hakeemmushtaq) | User (awais) | Viewer (general) |
|---|---|---|---|
| Total balance, money in/out, daily report | Yes | No | No |
| Send parcel, receive money / return, expenses | Yes | Yes | No |
| Fill empty boxes of a saved parcel later | Yes | Yes | No |
| Change a box that is already filled | Yes | No | No |
| Delete a parcel | No one | No one | No one |
| Today's parcels, production, stock | Yes | Yes | Yes |

These rules are enforced by the database itself, not only by the website.

## One time setup (about 10 minutes)

1. Make a free account at supabase.com and create a **New project** (any name, region close to Pakistan such as Mumbai or Singapore).
2. Open **SQL Editor**, choose **New query**, paste everything from `supabase/setup.sql`, and press **Run**.
3. Open **Authentication > Sign In / Providers > Email** and turn **off** "Allow new users to sign up", so nobody else can make an account.
4. Open **Authentication > Users > Add user > Create new user** three times, with **Auto Confirm User** ticked:
   - `hakeemmushtaq@honeymix.app` with the admin password
   - `awais@honeymix.app` with Awais's password
   - `general@honeymix.app` with the general password
5. Open **Project Settings > API** and copy the **Project URL** and the **anon public** key into `config.js`.
6. Put the website online, for example with GitHub Pages (repository **Settings > Pages**, deploy from the branch that has these files, folder `/ (root)`), or Netlify / Vercel.

On the website people log in with only the first part of the email: `hakeemmushtaq`, `awais`, `general`.
