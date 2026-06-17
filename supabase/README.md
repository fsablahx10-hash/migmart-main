# Supabase setup

## 1. Run the schema

1. Open [Supabase Dashboard](https://supabase.com/dashboard) → your project
2. Go to **SQL Editor** → **New query**
3. Paste the contents of [`schema.sql`](./schema.sql)
4. Click **Run**

This creates:

| Table | Purpose |
|---|---|
| `profiles` | User points, tier, onboarding state |
| `user_events` | Activity audit log |
| `spin_events` | Spin wheel outcomes |
| `point_ledger` | Points transaction history |
| `achievements` | Badge definitions (pre-seeded) |
| `user_achievements` | Unlocked badges per user |

It also sets up RLS policies, the `unlock_achievement` RPC, auto-profile creation on signup, and realtime for the admin dashboard.

## 2. Auth redirect URLs

In **Authentication → URL Configuration**, add:

- `http://localhost:3000/auth/callback`
- `https://migmart.vercel.app/auth/callback` (production)

## 3. Make yourself admin (optional)

After signing up, run in SQL Editor (replace with your email):

```sql
update public.profiles
set is_admin = true
where user_id = (
  select id from auth.users where email = 'you@example.com'
);
```

## 4. Restart the app

```bash
npm run dev
```
