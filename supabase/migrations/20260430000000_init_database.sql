-- ========== EXTENSIONS ==========
-- Enable PostGIS for Geospatial Features
CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA extensions;

-- ========== ENUMS ==========
CREATE TYPE public.user_role AS ENUM ('donatur', 'penerima', 'admin');
CREATE TYPE public.listing_status AS ENUM ('available', 'claimed', 'completed', 'expired');
CREATE TYPE public.claim_status AS ENUM ('pending_pickup', 'completed', 'auto_cancelled');

-- ========== TABLES ==========

-- 1. Profiles Table (Extends auth.users)
CREATE TABLE public.profiles (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    role public.user_role NOT NULL,
    organization_name VARCHAR(255) NOT NULL,
    address TEXT NOT NULL,
    latitude DOUBLE PRECISION,
    longitude DOUBLE PRECISION,
    location geometry(Point, 4326), -- EPSG:4326 for WGS 84 (GPS)
    contact_name VARCHAR(255) NOT NULL,
    phone_number VARCHAR(50) NOT NULL,
    is_verified BOOLEAN DEFAULT false,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Index for scalable and fast Geofencing queries
CREATE INDEX profiles_location_idx ON public.profiles USING GIST (location);


-- 2. Food Listings Table
CREATE TABLE public.food_listings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    donatur_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    title VARCHAR(255) NOT NULL,
    food_category VARCHAR(100) NOT NULL,
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    weight_kg DECIMAL(10,2) NOT NULL CHECK (weight_kg > 0), -- For Carbon Emission Calculations
    expiry_time TIMESTAMPTZ NOT NULL,
    status public.listing_status DEFAULT 'available',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Index for fast filtering of available & non-expired listings
CREATE INDEX food_listings_status_expire_idx ON public.food_listings (status, expiry_time);


-- 3. Claims (Transactions) Table
CREATE TABLE public.claims (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    listing_id UUID NOT NULL REFERENCES public.food_listings(id) ON DELETE CASCADE,
    penerima_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    status public.claim_status DEFAULT 'pending_pickup',
    claimed_at TIMESTAMPTZ DEFAULT NOW(),
    completed_at TIMESTAMPTZ
);


-- ========== TRIGGERS ==========

-- Function to handle `updated_at` automatically
CREATE OR REPLACE FUNCTION public.handle_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER update_profiles_updated_at BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();
CREATE TRIGGER update_food_listings_updated_at BEFORE UPDATE ON public.food_listings FOR EACH ROW EXECUTE FUNCTION public.handle_updated_at();


-- ========== ROW LEVEL SECURITY (RLS) ==========

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.food_listings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.claims ENABLE ROW LEVEL SECURITY;

-- Profiles RLS
CREATE POLICY "Public read verified profiles" ON public.profiles FOR SELECT USING (true);
CREATE POLICY "Users update own profile" ON public.profiles FOR UPDATE USING (auth.uid() = id);

-- Food Listings RLS
-- Semua orang bisa lihat listing yang 'available'
CREATE POLICY "Anyone can read available listing" ON public.food_listings FOR SELECT USING (status = 'available');
-- Donatur bisa edit dan buat listing miliknya sendiri
CREATE POLICY "Donatur can insert their listings" ON public.food_listings FOR INSERT WITH CHECK (auth.uid() = donatur_id);
CREATE POLICY "Donatur can update their listings" ON public.food_listings FOR UPDATE USING (auth.uid() = donatur_id);

-- Claims RLS
-- Penerima dan Donatur terkait bisa baca
CREATE POLICY "Related users can read claims" ON public.claims FOR SELECT USING (auth.uid() = penerima_id OR auth.uid() IN (SELECT donatur_id FROM public.food_listings WHERE id = listing_id));
-- Penerima bisa membuat claim (batas verifikasi bisa ditangani di backend/RPc)
CREATE POLICY "Penerima can insert claim" ON public.claims FOR INSERT WITH CHECK (auth.uid() = penerima_id);
CREATE POLICY "Related users can update claim" ON public.claims FOR UPDATE USING (auth.uid() = penerima_id OR auth.uid() IN (SELECT donatur_id FROM public.food_listings WHERE id = listing_id));
