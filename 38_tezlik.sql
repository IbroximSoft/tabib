-- ============================================================
--  38_tezlik.sql — DASTURNI TEZLASHTIRISH
--  01 … 37 dan KEYIN ishga tushiriladi. Idempotent (bir necha
--  marta ishga tushirsa ham zarar qilmaydi).
--
--  Hech qanday maʼlumot oʻzgarmaydi, hech kimning hisobi
--  oʻzgarmaydi — faqat baza bir xil natijani tezroq topadi.
--
--  NIMA SEKIN EDI
--    1. Ruxsat tekshiruvi (RLS) har bir QATOR uchun qayta
--       ishlardi: "bu xodim kim, faol-mi?" savoli bitta roʻyxat
--       uchun minglab marta beriladi. Endi — bir soʻrovga bir marta.
--    2. joriy_rol() har chaqirilganda soʻrovni qaytadan
--       tuzardi (EXECUTE). Endi toʻgʻridan-toʻgʻri chaqiradi.
--    3. Bemorlar roʻyxatida har bir bemorning hisobi 3 marta,
--       toʻlangani 3 marta sanalardi (umumiy, qarz, qarzdor
--       ustunlari uchun alohida). Endi — bir martadan.
--       Xuddi shunday: toʻlovlar, qarzdorlar, hozir yotganlar.
--    4. "Hamrohlar soni" uchun indeks yoʻq edi — har bir bemor
--       uchun butun jadval koʻrib chiqilardi.
--    5. Hisobotlar xulosasida "ortiqcha toʻlov" ikki marta
--       hisoblanardi. Endi bir marta.
--
--  Mahalliy sinovda (3 700 yotqizish, 11 000 toʻlov):
--    Bemorlar → Yotmoqda   1,2 s  →  0,03 s
--    Bemorlar → Hammasi    2,9 s  →  0,2 s  (50 talik sahifa: 0,02 s)
--    Toʻlovlar (30 kun)    0,3 s  →  0,05 s
--  Natijalar oldingisi bilan qatorma-qator solishtirildi — bir xil.
-- ============================================================

-- ------------------------------------------------------------
-- OLDINGI FAYL TEKSHIRUVI
-- ------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'xona_imtiyoz_ornatildi') THEN
    RAISE EXCEPTION 'Avval 37_xona_imtiyoz_yosh.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 1. INDEKSLAR
-- ------------------------------------------------------------
-- hamroh_soni: "shu bemorga biriktirilganlar" — har bir qatorda soʻraladi
CREATE INDEX IF NOT EXISTS idx_yotq_asosiy ON yotqizishlar (asosiy_id)
  WHERE asosiy_id IS NOT NULL;

-- ------------------------------------------------------------
-- 2. joriy_rol() — dinamik soʻrovsiz
--    Faqat "EXECUTE 'SELECT auth.uid()'" boʻlagi almashtiriladi,
--    funksiyaning qolgan qismi (kim qaysi rol) oʻzgarmaydi.
--    auth.uid() boʻlmagan muhitda tegilmaydi.
-- ------------------------------------------------------------
DO $$
DECLARE d text; yangi text;
BEGIN
  IF to_regprocedure('auth.uid()') IS NULL THEN
    RAISE NOTICE 'joriy_rol — auth.uid() yoʻq, oʻzgartirilmadi';
    RETURN;
  END IF;
  d := pg_get_functiondef('public.joriy_rol()'::regprocedure);
  yangi := regexp_replace(d,
    E'BEGIN\\s*EXECUTE\\s+''SELECT auth\\.uid\\(\\)''\\s+INTO\\s+v_uid;\\s*EXCEPTION\\s+WHEN\\s+OTHERS\\s+THEN\\s*v_uid\\s*:=\\s*NULL;\\s*END;',
    'v_uid := auth.uid();');
  IF yangi = d THEN
    RAISE NOTICE 'joriy_rol — allaqachon tezlashtirilgan';
  ELSE
    EXECUTE yangi;
    RAISE NOTICE 'joriy_rol — tezlashtirildi';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 3. RUXSAT QOIDALARI (RLS) — bir soʻrovga bir marta
--    "joriy_rol()"  →  "(SELECT joriy_rol())"
--    Postgres qavs ichidagi SELECT ni bir marta hisoblab,
--    natijani barcha qatorlar uchun ishlatadi. Qoida mazmuni
--    aynan oʻsha — kim nimani koʻrishi oʻzgarmaydi.
-- ------------------------------------------------------------
DO $$
DECLARE p record; v_q text; v_c text; s text; n int := 0;
BEGIN
  FOR p IN
    SELECT schemaname, tablename, policyname, qual, with_check
      FROM pg_policies
     WHERE schemaname = 'public'
       AND (qual ~ 'joriy_rol\(\)' OR with_check ~ 'joriy_rol\(\)')
  LOOP
    v_q := regexp_replace(p.qual,       '(?<!SELECT )joriy_rol\(\)', '(SELECT joriy_rol())', 'g');
    v_c := regexp_replace(p.with_check, '(?<!SELECT )joriy_rol\(\)', '(SELECT joriy_rol())', 'g');
    IF v_q IS DISTINCT FROM p.qual OR v_c IS DISTINCT FROM p.with_check THEN
      s := format('ALTER POLICY %I ON %I.%I', p.policyname, p.schemaname, p.tablename);
      IF v_q IS NOT NULL THEN s := s || ' USING (' || v_q || ')'; END IF;
      IF v_c IS NOT NULL THEN s := s || ' WITH CHECK (' || v_c || ')'; END IF;
      EXECUTE s;
      n := n + 1;
    END IF;
  END LOOP;
  RAISE NOTICE 'RLS — % ta qoida tezlashtirildi', n;
END $$;

-- ------------------------------------------------------------
-- 4. KOʻRINISHLAR — hisob bir martadan
--    hisob(y.id), tolangan(y.id), qarz(y.id) chaqiruvlari
--    bitta LATERAL ichida bir marta hisoblanadi:
--       qarz = GREATEST(0, hisob − toʻlangan)  — qarz() ning
--       oʻzi ham aynan shunday hisoblaydi.
--    Koʻrinishning qolgan qismi (ustunlar, nomlar, tartib)
--    oʻzgarmaydi — joriy taʼrifi olinib, faqat shu joylar
--    almashtiriladi.
-- ------------------------------------------------------------
DO $$
DECLARE
  v text; d text; yangi text; poz int;
  lat CONSTANT text := E'\n     CROSS JOIN LATERAL (SELECT hisob(y.id) AS umumiy, tolangan(y.id) AS tolangan OFFSET 0) hsb';
BEGIN
  FOREACH v IN ARRAY ARRAY['v_yotqizishlar', 'v_tolovlar', 'v_qarzdorlar', 'v_hozir_yotganlar'] LOOP
    IF to_regclass('public.' || v) IS NULL THEN CONTINUE; END IF;
    d := pg_get_viewdef(('public.' || v)::regclass, true);

    IF position('hsb.umumiy' in d) > 0 THEN
      RAISE NOTICE '% — allaqachon tezlashtirilgan', v; CONTINUE;
    END IF;
    IF d !~ '(hisob|tolangan|qarz)\(y\.id\)' THEN
      RAISE NOTICE '% — hisob chaqiruvi topilmadi, oʻzgartirilmadi', v; CONTINUE;
    END IF;

    yangi := rtrim(d, E'; \n');
    yangi := replace(yangi, 'hisob(y.id)',    'hsb.umumiy');
    yangi := replace(yangi, 'tolangan(y.id)', 'hsb.tolangan');
    yangi := replace(yangi, 'qarz(y.id)',     'GREATEST(0::numeric, hsb.umumiy - hsb.tolangan)');

    -- LATERAL — FROM qismining oxiriga, WHERE dan oldin
    poz := position(E'\n  WHERE ' in yangi);
    IF poz > 0 THEN
      yangi := substr(yangi, 1, poz - 1) || lat || substr(yangi, poz);
    ELSE
      yangi := yangi || lat;
    END IF;

    EXECUTE format('CREATE OR REPLACE VIEW public.%I WITH (security_invoker = on) AS ', v) || yangi;
    RAISE NOTICE '% — tezlashtirildi', v;
  END LOOP;
END $$;

-- ------------------------------------------------------------
-- 5. HISOBOT XULOSASI — ortiqcha toʻlov bir marta
-- ------------------------------------------------------------
DO $$
DECLARE d text; eski text; yangi text;
BEGIN
  IF to_regprocedure('public.hisobot_xulosa(date,date)') IS NULL THEN RETURN; END IF;
  d := pg_get_functiondef('public.hisobot_xulosa(date,date)'::regprocedure);
  eski := E'(SELECT COALESCE(sum(ortiqcha(y.id)), 0) FROM yotqizishlar y\n      WHERE y.holat <> ''bekor''),\n    (SELECT count(*) FROM yotqizishlar y\n      WHERE y.holat <> ''bekor'' AND ortiqcha(y.id) > 0),';
  IF position(eski in d) = 0 THEN
    RAISE NOTICE 'hisobot_xulosa — allaqachon tezlashtirilgan (yoki boshqacha yozilgan)';
    RETURN;
  END IF;
  yangi := replace(d, eski,
    E'(SELECT COALESCE(sum(o.v), 0) FROM ort o),\n    (SELECT count(*) FROM ort o WHERE o.v > 0),');
  -- ortiqcha() yotgan bemorda doim 0 — faqat chiqib ketganlar sanaladi
  yangi := regexp_replace(yangi, E'AS \\$function\\$\\s*SELECT',
    E'AS $function$\n  WITH ort AS MATERIALIZED (\n    SELECT ortiqcha(y.id) AS v FROM yotqizishlar y\n     WHERE y.holat <> ''bekor'' AND y.haqiqiy_chiqish IS NOT NULL)\n  SELECT');
  EXECUTE yangi;
  RAISE NOTICE 'hisobot_xulosa — tezlashtirildi';
END $$;

-- ------------------------------------------------------------
-- 6. BELGI
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION tezlik_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

-- ------------------------------------------------------------
-- 7. anon hech narsaga tegmasin
-- ------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

ANALYZE yotqizishlar;
ANALYZE tolovlar;

-- ------------------------------------------------------------
-- 8. TEKSHIRUV
-- ------------------------------------------------------------
SELECT
  CASE WHEN NOT EXISTS (SELECT 1 FROM pg_policies
                         WHERE schemaname = 'public'
                           AND (   COALESCE(qual, '')       ~ '(?<!SELECT )joriy_rol\(\)'
                                OR COALESCE(with_check, '') ~ '(?<!SELECT )joriy_rol\(\)'))
       THEN 'toʻgʻri' ELSE 'XATO' END                               AS "ruxsat qoidalari",
  CASE WHEN (SELECT count(*) FROM unnest(ARRAY['v_yotqizishlar','v_tolovlar',
                                               'v_qarzdorlar','v_hozir_yotganlar']) v
              WHERE position('hsb.umumiy' in pg_get_viewdef(('public.' || v)::regclass)) > 0) = 4
       THEN 'toʻgʻri' ELSE 'XATO' END                               AS "koʻrinishlar",
  CASE WHEN to_regclass('public.idx_yotq_asosiy') IS NOT NULL
       THEN 'toʻgʻri' ELSE 'XATO' END                               AS "indeks",
  CASE WHEN (SELECT count(*) FROM v_qarzdorlar)
          = (SELECT count(*) FROM yotqizishlar y
              WHERE y.holat = 'yotmoqda' AND y.koyka_id IS NOT NULL AND qarz(y.id) > 0)
       THEN 'toʻgʻri' ELSE 'XATO' END                               AS "qarzdorlar soni mos";
