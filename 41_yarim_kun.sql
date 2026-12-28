-- ============================================================
--  41_yarim_kun.sql
--  40_mijoz_talablari.sql dan KEYIN ishga tushiriladi. Qayta
--  ishga tushirsa ham zarar qilmaydi.
--
--  YARIM KUNLIK HISOB
--    Bemor kuniga 2 ta muolaja oladi: chegara soatigacha (14:00)
--    birinchisi, undan keyin ikkinchisi. Hisob endi olingan
--    muolajalar soniga qarab: 1 muolaja = yarim kun.
--      1-kuni 08:00 da kelib, 7-kuni 11:00 da ketsa  — 6,5 kun
--      1-kuni 16:00 da kelib, 3-kuni 11:00 da ketsa  — 2 kun
--    Bu bemorlarga davolanishda 3 soatlik imtiyoz qoʻllanmaydi.
--    Dam olish kunlari avvalgidek sutka bilan hisoblanadi.
--    Chegara soati: tariflar.muolaja_soat (Sozlamalarda).
--
--  FAQAT YANGI BEMORLARGA. Shu fayl ishga tushgan paytda bazada
--  bor hamma yozuv eski qoidada qoladi (yarim_kun = false).
--  Oxirida hamma hisob solishtiriladi — bittasi ham farq qilsa,
--  hammasi bekor boʻladi.
-- ============================================================
BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.mijoz_talablari_ornatildi()') IS NULL THEN
    RAISE EXCEPTION 'Avval 40_mijoz_talablari.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

DROP TABLE IF EXISTS pg_temp.oldingi_41;
CREATE TEMP TABLE oldingi_41 ON COMMIT DROP AS
SELECT y.id, hisob(y.id) AS hisob, tolangan(y.id) AS tolangan,
       to_jsonb(y) - 'yarim_kun' AS yozuv
  FROM yotqizishlar y;

-- ------------------------------------------------------------
-- 1. BELGI: borlari — eski qoida, bundan keyin yozilganlari — yangi
-- ------------------------------------------------------------
ALTER TABLE yotqizishlar ADD COLUMN IF NOT EXISTS yarim_kun boolean NOT NULL DEFAULT false;
ALTER TABLE yotqizishlar ALTER COLUMN yarim_kun SET DEFAULT true;
COMMENT ON COLUMN yotqizishlar.yarim_kun IS
  'true — hisob muolajalar soniga qarab (yarim kunlik); false — eski 24 soatlik sutka.';

INSERT INTO tariflar (kalit, qiymat, izoh)
VALUES ('muolaja_soat', 14, 'Birinchi va ikkinchi muolaja orasidagi chegara soati')
ON CONFLICT (kalit) DO NOTHING;

-- ------------------------------------------------------------
-- 2. MUOLAJALAR SONI
--    Har kun ikkita yarimga boʻlinadi. Kelgan yarmi ham, ketgan
--    yarmi ham hisobga kiradi.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION muolaja_soni(p_boshi timestamptz, p_oxir timestamptz)
RETURNS int LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE b timestamp; o timestamp; ch interval;
BEGIN
  IF p_boshi IS NULL OR p_oxir IS NULL OR p_oxir <= p_boshi THEN RETURN 0; END IF;
  b := p_boshi AT TIME ZONE 'Asia/Tashkent';
  o := p_oxir  AT TIME ZONE 'Asia/Tashkent';
  SELECT qiymat * interval '1 hour' INTO ch FROM tariflar
   WHERE kalit = 'muolaja_soat' AND qiymat BETWEEN 1 AND 23;
  ch := COALESCE(ch, interval '14 hours');
  RETURN (o::date - b::date) * 2
       + CASE WHEN o - date_trunc('day', o) >= ch THEN 1 ELSE 0 END
       - CASE WHEN b - date_trunc('day', b) >= ch THEN 1 ELSE 0 END
       + 1;
END $$;

-- Koʻrsatish uchun: 6 yoki 6.5
CREATE OR REPLACE FUNCTION yotgan_kunlar(p_yarim boolean, p_boshi timestamptz, p_oxir timestamptz)
RETURNS numeric LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT CASE WHEN p_yarim THEN round(muolaja_soni(p_boshi, p_oxir) / 2.0, 1)
              ELSE sutka_soni(p_boshi, p_oxir)::numeric END
$$;

-- ------------------------------------------------------------
-- 3. HISOB VA CHIQARISH
--    Oxirgi davolanish bosqichi muolajada sanaladi: kun ham, kurs
--    ham 2 ga koʻpaytiriladi (7 kun = 14 muolaja), formula oʻsha.
--    Oldingi yopilgan bosqichlar kelgan soatda tugaydi — ular doim
--    butun kun, shuning uchun oʻzgarmaydi.
-- ------------------------------------------------------------
DO $$
DECLARE r record; d text; eski text; yangi text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      ('public.hisob(int)',          'y',   'now()'),
      ('public.trg_qarz_tekshir()',  'NEW', 'NEW.haqiqiy_chiqish')) t(f, q, oxir)
  LOOP
    d := pg_get_functiondef(r.f::regprocedure);
    CONTINUE WHEN position('muolaja_soni' in d) > 0;
    eski := format('v_kun := kurs_kun_cheki(%1$s.holat_turi, v_kun, %1$s.kurs_oldin_kun);', r.q);
    IF position(eski in d) = 0 THEN
      RAISE EXCEPTION '% kutilganidek emas — oʻzgartirilmadi.', r.f;
    END IF;
    yangi := eski || format('
  -- 41: yarim kunlik hisob
  IF %1$s.yarim_kun AND %1$s.holat_turi = ''davolanish'' AND v_kurs > 0 THEN
    v_kun := LEAST(
      muolaja_soni(COALESCE(%1$s.davr_boshi_vaqti,
                            %1$s.davr_boshi::timestamp AT TIME ZONE ''Asia/Tashkent''), %2$s),
      GREATEST(0, (v_kurs - COALESCE(%1$s.kurs_oldin_kun, 0)) * 2)::int);
    v_kurs := v_kurs * 2;
  END IF;', r.q, r.oxir);
    d := replace(d, eski, yangi);
    IF r.q = 'y' THEN
      IF position('avvalgi_summa, dam_kunlik_narx, kurs_oldin_kun' in d) = 0 THEN
        RAISE EXCEPTION 'hisob() kutilganidek emas — oʻzgartirilmadi.';
      END IF;
      d := replace(d, 'avvalgi_summa, dam_kunlik_narx, kurs_oldin_kun',
                      'avvalgi_summa, dam_kunlik_narx, kurs_oldin_kun, yarim_kun');
    ELSE
      IF position('''Bosqich hisobi: %s sutka (%s), shu' in d) = 0
         OR position('v_kun, NEW.holat_turi, pul_matn(v_joriy)' in d) = 0 THEN
        RAISE EXCEPTION 'trg_qarz_tekshir() kutilganidek emas — oʻzgartirilmadi.';
      END IF;
      d := replace(d, '''Bosqich hisobi: %s sutka (%s), shu', '''Bosqich hisobi: %s (%s), shu');
      d := replace(d, 'v_kun, NEW.holat_turi, pul_matn(v_joriy)',
        'CASE WHEN NEW.yarim_kun AND NEW.holat_turi = ''davolanish''
                     THEN v_kun || '' muolaja'' ELSE v_kun || '' sutka'' END,
               NEW.holat_turi, pul_matn(v_joriy)');
    END IF;
    EXECUTE d;
  END LOOP;
END $$;

-- ------------------------------------------------------------
-- 4. KOʻRSATISH: roʻyxat, chek va hisobotda 6,5 kun
-- ------------------------------------------------------------
DO $$
DECLARE r record; d text; poz int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      ('yarim_kun', 'y.yarim_kun'),
      ('hisob_kun', 'yotgan_kunlar(y.yarim_kun, y.kirish_vaqti, COALESCE(y.haqiqiy_chiqish, now())) AS hisob_kun')
    ) t(ustun, ifoda)
  LOOP
    CONTINUE WHEN EXISTS (SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'v_yotqizishlar' AND column_name = r.ustun);
    d := pg_get_viewdef('public.v_yotqizishlar'::regclass, true);
    poz := position(E'\n   FROM ' in d);
    IF poz = 0 THEN RAISE EXCEPTION 'v_yotqizishlar kutilganidek emas — oʻzgartirilmadi.'; END IF;
    EXECUTE 'CREATE OR REPLACE VIEW public.v_yotqizishlar WITH (security_invoker = on) AS '
      || rtrim(substr(d, 1, poz - 1) || E',\n    ' || r.ifoda || substr(d, poz), E'; \n');
  END LOOP;
END $$;

DO $$
DECLARE f regprocedure; d text; nom text; eski text := 'sutka_soni(y.kirish_vaqti, COALESCE(y.haqiqiy_chiqish, now()))';
BEGIN
  FOREACH nom IN ARRAY ARRAY['chek(int)', 'hisobot_bemorlar(date,date)'] LOOP
    f := ('public.' || nom)::regprocedure;
    d := pg_get_functiondef(f);
    CONTINUE WHEN position('yotgan_kunlar(' in d) > 0;
    IF position(eski in d) = 0 OR position('yotgan_kun integer' in d) = 0 THEN
      RAISE EXCEPTION '% kutilganidek emas — oʻzgartirilmadi.', nom;
    END IF;
    d := replace(d, eski, 'yotgan_kunlar(y.yarim_kun, y.kirish_vaqti, COALESCE(y.haqiqiy_chiqish, now()))');
    d := replace(d, 'yotgan_kun integer', 'yotgan_kun numeric');
    EXECUTE 'DROP FUNCTION ' || f;      -- ustun turi oʻzgargani uchun
    EXECUTE d;
    EXECUTE 'REVOKE ALL ON FUNCTION public.' || nom || ' FROM PUBLIC';
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
      EXECUTE 'GRANT EXECUTE ON FUNCTION public.' || nom || ' TO authenticated';
    END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION yarim_kun_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

-- ------------------------------------------------------------
-- HIMOYA
-- ------------------------------------------------------------
DO $$
DECLARE v_farq int; v_eski int; v_yangi int;
BEGIN
  SELECT count(*) INTO v_farq
    FROM oldingi_41 o JOIN yotqizishlar y ON y.id = o.id
   WHERE (o.hisob, o.tolangan, o.yozuv)
         IS DISTINCT FROM (hisob(y.id), tolangan(y.id), to_jsonb(y) - 'yarim_kun');
  SELECT count(*) INTO v_eski FROM oldingi_41;
  SELECT count(*) INTO v_yangi FROM yotqizishlar;
  IF v_farq > 0 OR v_eski <> v_yangi THEN
    RAISE EXCEPTION 'TOʻXTATILDI: % ta bemorning hisobi oʻzgardi. Hech narsa saqlanmadi.', v_farq;
  END IF;
END $$;

SELECT count(*) AS "tekshirilgan yozuvlar", 'hammasi oʻzgarishsiz' AS "natija" FROM oldingi_41;

COMMIT;

NOTIFY pgrst, 'reload schema';
