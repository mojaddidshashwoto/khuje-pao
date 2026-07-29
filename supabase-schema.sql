-- ============================================
-- Khuje Pao (খুঁজে পাও) Database Schema
-- Hyper-Local Lost & Found Platform for Dhaka
-- ============================================

-- Extensions
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pg_trgm";

-- ============================================
-- 1. PROFILES TABLE
-- ============================================
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  full_name TEXT,
  phone TEXT,
  area TEXT,
  karma_points INTEGER DEFAULT 0,
  total_reward_earned INTEGER DEFAULT 0,
  bkash_number TEXT,
  urgent_posts_meta JSONB DEFAULT '{"count": 0, "last_reset": "2026-01-01T00:00:00Z"}'::jsonb,
  avatar_url TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Profiles are readable by authenticated users" ON public.profiles;
CREATE POLICY "Profiles are readable by authenticated users" ON public.profiles
  FOR SELECT USING (true);

DROP POLICY IF EXISTS "Users can update own profile" ON public.profiles;
CREATE POLICY "Users can update own profile" ON public.profiles
  FOR UPDATE USING (auth.uid() = id);

DROP POLICY IF EXISTS "Users can insert own profile" ON public.profiles;
CREATE POLICY "Users can insert own profile" ON public.profiles
  FOR INSERT WITH CHECK (auth.uid() = id);

-- ============================================
-- 2. ITEMS TABLE
-- ============================================
CREATE TABLE IF NOT EXISTS public.items (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  type TEXT NOT NULL CHECK (type IN ('lost', 'found')),
  title TEXT NOT NULL,
  description TEXT NOT NULL,
  photo_urls JSONB DEFAULT '[]'::jsonb,
  location_lat FLOAT8,
  location_lng FLOAT8,
  area_name TEXT NOT NULL,
  landmark TEXT,
  secret_code TEXT,
  reward_amount INTEGER,
  is_urgent BOOLEAN DEFAULT FALSE,
  urgent_until TIMESTAMPTZ,
  status TEXT DEFAULT 'active' CHECK (status IN ('active', 'matched', 'returned', 'closed')),
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Items are readable by authenticated users" ON public.items;
CREATE POLICY "Items are readable by authenticated users" ON public.items
  FOR SELECT USING (true);

DROP POLICY IF EXISTS "Users can insert own items" ON public.items;
CREATE POLICY "Users can insert own items" ON public.items
  FOR INSERT WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can update own items" ON public.items;
CREATE POLICY "Users can update own items" ON public.items
  FOR UPDATE USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can delete own items" ON public.items;
CREATE POLICY "Users can delete own items" ON public.items
  FOR DELETE USING (auth.uid() = user_id);

-- Indexes for items
CREATE INDEX IF NOT EXISTS idx_items_area_type_status ON public.items(area_name, type, status);
CREATE INDEX IF NOT EXISTS idx_items_created ON public.items(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_items_trgm ON public.items USING gin (title gin_trgm_ops, description gin_trgm_ops);

-- Trigger for urgent expiration calculation
CREATE OR REPLACE FUNCTION public.handle_item_urgent_expiration()
RETURNS TRIGGER AS $$
BEGIN
  IF NEW.is_urgent IS TRUE AND (OLD IS NULL OR OLD.is_urgent IS FALSE) THEN
    NEW.urgent_until := NOW() + INTERVAL '24 hours';
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trigger_set_item_urgent_until ON public.items;
CREATE TRIGGER trigger_set_item_urgent_until
  BEFORE INSERT OR UPDATE ON public.items
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_item_urgent_expiration();

-- ============================================
-- 3. MATCHES TABLE
-- ============================================
CREATE TABLE IF NOT EXISTS public.matches (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  lost_item_id UUID NOT NULL REFERENCES public.items(id) ON DELETE CASCADE,
  found_item_id UUID NOT NULL REFERENCES public.items(id) ON DELETE CASCADE,
  initiator_user_id UUID NOT NULL REFERENCES public.profiles(id),
  status TEXT DEFAULT 'pending' CHECK (status IN (
    'pending', 'proof_requested', 'proof_shared',
    'proof_accepted', 'proof_rejected', 'returned', 'cancelled'
  )),
  returned_confirmed_by_owner BOOLEAN DEFAULT FALSE,
  returned_confirmed_by_finder BOOLEAN DEFAULT FALSE,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  CONSTRAINT unique_match_pair UNIQUE (lost_item_id, found_item_id)
);

ALTER TABLE public.matches ENABLE ROW LEVEL SECURITY;

-- Helper function to check match participation
CREATE OR REPLACE FUNCTION public.is_match_participant(p_match_id UUID, p_user_id UUID)
RETURNS BOOLEAN AS $$
DECLARE
  v_is_participant BOOLEAN;
BEGIN
  SELECT EXISTS (
    SELECT 1 FROM public.matches m
    JOIN public.items i1 ON m.lost_item_id = i1.id
    JOIN public.items i2 ON m.found_item_id = i2.id
    WHERE m.id = p_match_id
    AND (i1.user_id = p_user_id OR i2.user_id = p_user_id)
  ) INTO v_is_participant;
  
  RETURN v_is_participant;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP POLICY IF EXISTS "Participants can view matches" ON public.matches;
CREATE POLICY "Participants can view matches" ON public.matches
  FOR SELECT USING (public.is_match_participant(id, auth.uid()));

DROP POLICY IF EXISTS "Authenticated users can create matches" ON public.matches;
CREATE POLICY "Authenticated users can create matches" ON public.matches
  FOR INSERT WITH CHECK (auth.uid() = initiator_user_id);

DROP POLICY IF EXISTS "Participants can update matches" ON public.matches;
CREATE POLICY "Participants can update matches" ON public.matches
  FOR UPDATE USING (public.is_match_participant(id, auth.uid()));

-- ============================================
-- 4. MESSAGES TABLE
-- ============================================
CREATE TABLE IF NOT EXISTS public.messages (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  match_id UUID NOT NULL REFERENCES public.matches(id) ON DELETE CASCADE,
  sender_id UUID REFERENCES public.profiles(id),
  content TEXT NOT NULL,
  type TEXT DEFAULT 'text' CHECK (type IN ('text', 'proof_upload', 'system')),
  proof_file_url TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Participants can view messages" ON public.messages;
CREATE POLICY "Participants can view messages" ON public.messages
  FOR SELECT USING (public.is_match_participant(match_id, auth.uid()));

DROP POLICY IF EXISTS "Participants can send messages" ON public.messages;
CREATE POLICY "Participants can send messages" ON public.messages
  FOR INSERT WITH CHECK (
    public.is_match_participant(match_id, auth.uid())
  );

CREATE INDEX IF NOT EXISTS idx_messages_match_created ON public.messages(match_id, created_at);

-- ============================================
-- 5. NOTIFICATIONS TABLE
-- ============================================
CREATE TABLE IF NOT EXISTS public.notifications (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  type TEXT NOT NULL,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  match_id UUID REFERENCES public.matches(id),
  read BOOLEAN DEFAULT FALSE,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users view own notifications" ON public.notifications;
CREATE POLICY "Users view own notifications" ON public.notifications
  FOR SELECT USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users update own notifications" ON public.notifications;
CREATE POLICY "Users update own notifications" ON public.notifications
  FOR UPDATE USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "System insert notifications" ON public.notifications;
CREATE POLICY "System insert notifications" ON public.notifications
  FOR INSERT WITH CHECK (true);

CREATE INDEX IF NOT EXISTS idx_notifications_user_created ON public.notifications(user_id, created_at DESC);

-- ============================================
-- 6. REWARD CLAIMS TABLE
-- ============================================
CREATE TABLE IF NOT EXISTS public.reward_claims (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  match_id UUID UNIQUE NOT NULL REFERENCES public.matches(id) ON DELETE CASCADE,
  amount INTEGER NOT NULL,
  paid_by_owner BOOLEAN DEFAULT FALSE,
  paid_at TIMESTAMPTZ,
  finder_bkash_number TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.reward_claims ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Participants view reward claims" ON public.reward_claims;
CREATE POLICY "Participants view reward claims" ON public.reward_claims
  FOR SELECT USING (public.is_match_participant(match_id, auth.uid()));

DROP POLICY IF EXISTS "Participants update reward claims" ON public.reward_claims;
CREATE POLICY "Participants update reward claims" ON public.reward_claims
  FOR UPDATE USING (public.is_match_participant(match_id, auth.uid()));

DROP POLICY IF EXISTS "System insert reward claims" ON public.reward_claims;
CREATE POLICY "System insert reward claims" ON public.reward_claims
  FOR INSERT WITH CHECK (true);

-- ============================================
-- 7. SAFE EXCHANGE POINTS TABLE
-- ============================================
CREATE TABLE IF NOT EXISTS public.safe_exchange_points (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  name TEXT NOT NULL,
  address TEXT NOT NULL,
  lat FLOAT8 NOT NULL,
  lng FLOAT8 NOT NULL,
  area_name TEXT NOT NULL
);

ALTER TABLE public.safe_exchange_points ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Everyone can view safe exchange points" ON public.safe_exchange_points;
CREATE POLICY "Everyone can view safe exchange points" ON public.safe_exchange_points
  FOR SELECT USING (true);

-- Seed Safe Exchange Points across Dhaka
INSERT INTO public.safe_exchange_points (name, address, lat, lng, area_name) VALUES
  ('Gulshan Police Plaza Help Desk', 'Gulshan-1 Circle, Dhaka', 23.7788, 90.4167, 'Gulshan'),
  ('Banani Metro Station Concourse', 'Kamal Ataturk Ave, Banani', 23.7937, 90.4047, 'Banani'),
  ('Dhanmondi Model Thana Box', 'Road 27 (New 16), Dhanmondi', 23.7543, 90.3768, 'Dhanmondi'),
  ('Uttara Sector 3 Police Box', 'Jashimuddin Ave Crossing, Uttara', 23.8634, 90.3985, 'Uttara'),
  ('Mirpur 10 Metro Station Gate 2', 'Mirpur 10 Circle, Dhaka', 23.8069, 90.3687, 'Mirpur'),
  ('Mohammadpur Bus Stand Booth', 'Asad Ave, Mohammadpur', 23.7584, 90.3606, 'Mohammadpur'),
  ('Bashundhara City Security Desk', 'Panthapath, Kawran Bazar', 23.7508, 90.3872, 'Tejgaon'),
  ('Jamuna Future Park Info Desk', 'KA-244 Kuril, Pragati Sarani', 23.8135, 90.4242, 'Bashundhara'),
  ('Motijheel Shapla Chattar Police Booth', 'Motijheel C/A, Dhaka', 23.7260, 90.4175, 'Motijheel'),
  ('Old Dhaka Ahsan Manzil Guard Post', 'Kumartoli, Islampur, Old Dhaka', 23.7086, 90.4060, 'Old Dhaka')
ON CONFLICT DO NOTHING;

-- ============================================
-- STORAGE BUCKETS & RLS POLICIES
-- ============================================
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('item-photos', 'item-photos', true, 5242880, ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('proof-uploads', 'proof-uploads', false, 5242880, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO NOTHING;

-- Item Photos storage policies
DROP POLICY IF EXISTS "Public read item photos" ON storage.objects;
CREATE POLICY "Public read item photos" ON storage.objects
  FOR SELECT USING (bucket_id = 'item-photos');

DROP POLICY IF EXISTS "Auth upload item photos" ON storage.objects;
CREATE POLICY "Auth upload item photos" ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'item-photos' AND auth.role() = 'authenticated'
  );

-- Proof Uploads private storage policies
DROP POLICY IF EXISTS "Match participants read proof uploads" ON storage.objects;
CREATE POLICY "Match participants read proof uploads" ON storage.objects
  FOR SELECT USING (
    bucket_id = 'proof-uploads' AND (
      public.is_match_participant((storage.foldername(name))[1]::uuid, auth.uid())
    )
  );

DROP POLICY IF EXISTS "Match participants upload proof files" ON storage.objects;
CREATE POLICY "Match participants upload proof files" ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'proof-uploads' AND (
      public.is_match_participant((storage.foldername(name))[1]::uuid, auth.uid())
    )
  );

-- ============================================
-- ATOMIC SERVER-SIDE FUNCTIONS
-- ============================================

-- Handle new user signup stub profile
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER AS $$
BEGIN
  INSERT INTO public.profiles (id, phone, karma_points)
  VALUES (NEW.id, NEW.phone, 0)
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_user();

-- Trigger for notification on new match
CREATE OR REPLACE FUNCTION public.notify_on_match()
RETURNS TRIGGER AS $$
DECLARE
  v_lost_item RECORD;
  v_found_item RECORD;
BEGIN
  SELECT * INTO v_lost_item FROM public.items WHERE id = NEW.lost_item_id;
  SELECT * INTO v_found_item FROM public.items WHERE id = NEW.found_item_id;

  -- Notify lost item owner
  INSERT INTO public.notifications (user_id, type, title, body, match_id)
  VALUES (
    v_lost_item.user_id,
    'match_found',
    'Potential Match Found!',
    'Someone may have found your "' || v_lost_item.title || '". Check it out!',
    NEW.id
  );

  -- Notify found item poster
  IF v_found_item.user_id <> v_lost_item.user_id THEN
    INSERT INTO public.notifications (user_id, type, title, body, match_id)
    VALUES (
      v_found_item.user_id,
      'match_found',
      'Potential Match Found!',
      'Your found item "' || v_found_item.title || '" may match a lost post. Check it out!',
      NEW.id
    );
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_match_created ON public.matches;
CREATE TRIGGER on_match_created
  AFTER INSERT ON public.matches
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_on_match();

-- Atomic function: confirm_return(match_id, user_id)
CREATE OR REPLACE FUNCTION public.confirm_return(
  p_match_id UUID,
  p_user_id UUID
)
RETURNS VOID AS $$
DECLARE
  v_match RECORD;
  v_lost_item RECORD;
  v_found_item RECORD;
  v_is_owner BOOLEAN := FALSE;
  v_is_finder BOOLEAN := FALSE;
  v_both_confirmed BOOLEAN := FALSE;
BEGIN
  SELECT * INTO v_match FROM public.matches WHERE id = p_match_id;
  IF v_match IS NULL THEN
    RAISE EXCEPTION 'Match not found';
  END IF;

  SELECT * INTO v_lost_item FROM public.items WHERE id = v_match.lost_item_id;
  SELECT * INTO v_found_item FROM public.items WHERE id = v_match.found_item_id;

  IF v_lost_item.user_id = p_user_id THEN
    v_is_owner := TRUE;
  ELSIF v_found_item.user_id = p_user_id THEN
    v_is_finder := TRUE;
  ELSE
    RAISE EXCEPTION 'User is not a participant of this match';
  END IF;

  IF v_is_owner THEN
    UPDATE public.matches
    SET returned_confirmed_by_owner = TRUE
    WHERE id = p_match_id;
  END IF;

  IF v_is_finder THEN
    UPDATE public.matches
    SET returned_confirmed_by_finder = TRUE
    WHERE id = p_match_id;
  END IF;

  -- Re-read match to check if both are now confirmed
  SELECT * INTO v_match FROM public.matches WHERE id = p_match_id;
  IF v_match.returned_confirmed_by_owner IS TRUE AND v_match.returned_confirmed_by_finder IS TRUE THEN
    v_both_confirmed := TRUE;
  END IF;

  IF v_both_confirmed THEN
    -- Mark match and items as returned
    UPDATE public.matches SET status = 'returned' WHERE id = p_match_id;
    UPDATE public.items SET status = 'returned' WHERE id IN (v_match.lost_item_id, v_match.found_item_id);

    -- Award Karma: +10 to finder, +5 to owner
    UPDATE public.profiles SET karma_points = karma_points + 10 WHERE id = v_found_item.user_id;
    UPDATE public.profiles SET karma_points = karma_points + 5 WHERE id = v_lost_item.user_id;

    -- Create reward claim if lost item had reward
    IF v_lost_item.reward_amount IS NOT NULL AND v_lost_item.reward_amount > 0 THEN
      INSERT INTO public.reward_claims (match_id, amount, paid_by_owner)
      VALUES (p_match_id, v_lost_item.reward_amount, FALSE)
      ON CONFLICT (match_id) DO NOTHING;
    END IF;

    -- Notifications
    INSERT INTO public.notifications (user_id, type, title, body, match_id)
    VALUES (
      v_found_item.user_id,
      'returned_success',
      'Item Returned! 🌟',
      'Item return confirmed! You earned +10 karma points.',
      p_match_id
    );

    INSERT INTO public.notifications (user_id, type, title, body, match_id)
    VALUES (
      v_lost_item.user_id,
      'returned_success',
      'Item Returned! 🌟',
      'Item return confirmed! You earned +5 karma points.',
      p_match_id
    );
  END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Atomic function: mark_reward_paid(match_id, owner_user_id)
CREATE OR REPLACE FUNCTION public.mark_reward_paid(
  p_match_id UUID,
  p_owner_user_id UUID
)
RETURNS VOID AS $$
DECLARE
  v_match RECORD;
  v_lost_item RECORD;
  v_found_item RECORD;
  v_claim RECORD;
BEGIN
  SELECT * INTO v_match FROM public.matches WHERE id = p_match_id;
  IF v_match IS NULL THEN
    RAISE EXCEPTION 'Match not found';
  END IF;

  SELECT * INTO v_lost_item FROM public.items WHERE id = v_match.lost_item_id;
  SELECT * INTO v_found_item FROM public.items WHERE id = v_match.found_item_id;

  IF v_lost_item.user_id <> p_owner_user_id THEN
    RAISE EXCEPTION 'Only the lost item owner can mark reward as paid';
  END IF;

  SELECT * INTO v_claim FROM public.reward_claims WHERE match_id = p_match_id;
  IF v_claim IS NULL THEN
    RAISE EXCEPTION 'No reward claim found for this match';
  END IF;

  UPDATE public.reward_claims
  SET paid_by_owner = TRUE, paid_at = NOW()
  WHERE match_id = p_match_id;

  -- Update total reward earned for finder
  UPDATE public.profiles
  SET total_reward_earned = total_reward_earned + v_claim.amount
  WHERE id = v_found_item.user_id;

  -- Notify finder
  INSERT INTO public.notifications (user_id, type, title, body, match_id)
  VALUES (
    v_found_item.user_id,
    'reward_paid',
    'Reward Paid! 💰',
    'The owner has marked your reward of ৳' || v_claim.amount || ' as paid.',
    p_match_id
  );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Realtime Publications
ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
ALTER PUBLICATION supabase_realtime ADD TABLE public.matches;
