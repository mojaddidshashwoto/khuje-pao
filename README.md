# Khuje Pao (খুঁজে পাও) — Dhaka Lost & Found Platform

**Khuje Pao (খুঁজে পাও)** is a hyper-local lost & found community safety-net platform designed specifically for Dhaka, Bangladesh.

---

## 🎨 Visual Brand & Identity

- **Emerald Green (`#10B981`)**: Found & positive actions (light `#D1FAE5`, dark `#059669`).
- **Red (`#EF4444`)**: Lost & urgent actions (light `#FEE2E2`, dark `#DC2626`).
- **Reward Gold (`#F59E0B`)**: Reward badges on cream `#FEF3C7` background.
- **Canvas (`#F9FAFB`)**: Neutral mobile-first container with max-width ~430px.
- **Bangla Identity**: Logo title "Khuje Pao" with subtitle "খুঁজে পাও".

---

## 🚀 Tech Stack

- **Framework**: Next.js 14 App Router (TypeScript)
- **Styling**: Tailwind CSS
- **Backend & Database**: Supabase Auth (Phone OTP), Postgres (RLS enabled), Storage, Realtime
- **Maps**: Leaflet + `react-leaflet` (OpenStreetMap tiles)
- **State**: Zustand
- **Icons**: `lucide-react`

---

## 🛠️ Setup Instructions

### 1. Clone & Install Dependencies

```bash
cd khuje-pao
npm install
```

### 2. Configure Environment Variables

Create `.env.local` in the project root:

```env
NEXT_PUBLIC_SUPABASE_URL=https://rohjxwehtxtgeuekpduz.supabase.co
NEXT_PUBLIC_SUPABASE_ANON_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InJvaGp4d2VodHh0Z2V1ZWtwZHV6Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODUzNDY5NzIsImV4cCI6MjEwMDkyMjk3Mn0.bw3CDkYF57yYejuiQYSA1vSwkCXNys4a8jd01Cv34sk
NEXT_PUBLIC_DEV_OTP_MODE=true
```

### 3. Apply Database Migrations (Supabase Postgres)

Open your Supabase SQL Editor and run the contents of [`supabase-schema.sql`](./supabase-schema.sql) in order:

1. Enables `uuid-ossp` and `pg_trgm` extensions.
2. Creates `profiles`, `items`, `matches`, `messages`, `notifications`, `reward_claims`, and `safe_exchange_points` tables.
3. Sets up Row Level Security (RLS) policies on all tables.
4. Seeds 10 verified Safe Exchange Points across Dhaka (Police Plaza, Metro Stations, Malls).
5. Defines atomic PostgreSQL functions:
   - `is_match_participant(match_id, user_id)`
   - `confirm_return(match_id, user_id)` (atomic return + karma awards + reward claim creation)
   - `mark_reward_paid(match_id, owner_user_id)`
6. Enables Supabase Realtime publications on `messages`, `notifications`, and `matches`.

### 4. Run Development Server

```bash
npm run dev
```

Open [http://localhost:3000](http://localhost:3000) in your browser.

---

## 🧪 Local Dev & Test Mode

- Phone OTP can be tested locally using Bangladeshi numbers (`01XXXXXXXXX` or `+8801XXXXXXXXX`).
- Quick Dev Profile Switcher buttons on `/login` and `/profile` allow instant zero-config testing between Owner, Finder, and Dhaka neighbor accounts.

---

## 📁 Key Project Architecture

- `src/app/` — App Router pages (`/`, `/login`, `/onboarding`, `/feed`, `/post`, `/item/[id]`, `/messages`, `/messages/[matchId]`, `/notifications`, `/leaderboard`, `/profile`).
- `src/components/` — Navigation, Header, Leaflet interactive map (`MapComponent.tsx`), Item Cards.
- `src/lib/` — `dhaka-areas.ts` (15 zones + Haversine distance), `auto-matcher.ts` (stopword filtering & keyword overlap confidence engine), `phone-utils.ts`.
