-- ============================================================
--  34_qarovchi_chet_el.sql — CHET ELLIK QAROVCHI QOʻSHIMCHASI
--  01 … 33 dan KEYIN ishga tushiriladi. Idempotent.
--
--  MUAMMO
--    33-fayl chet el qoʻshimchasini qarovchiga ham qoʻshadigan
--    qildi, lekin qoʻshimcha miqdori bemorniki bilan BIR XIL
--    edi — umumiy "chet_el" tarifidan olinardi. Sozlamalarda
--    qarovchi uchun alohida joy yoʻq, shuning uchun uni
--    topib boʻlmasdi.
--
--    Solishtirish uchun: bemorning chet el qoʻshimchasi har bir
--    BOʻLIM uchun alohida belgilanadi (bolim_narxlari.chet_el),
--    qarovchi esa doim umumiy songa bogʻlangan qolgan edi.
--
--  YECHIM
--    tariflar jadvaliga yangi qator: "qarovchi_chet_el".
--      0  = ALOHIDA qoʻshimcha yoʻq — umumiy "chet_el" ishlatiladi
--           (migratsiyadan keyin aynan shunday, ya'ni hech narsa
--            oʻzgarmaydi);
--      >0 = chet ellik qarovchilar uchun aynan shu qoʻshimcha.
--
--    Xuddi 32-fayldagi xona_turlari.qarovchi_narxi kabi qoida:
--    nol qoldirilsa umumiysi, son qoʻyilsa oʻsha son.
--
--    Sozlamalarda u "Qarovchi narxi" kartasining boshida chiqadi.
-- ============================================================

-- ------------------------------------------------------------
-- OLDINGI FAYL TEKSHIRUVI
-- ------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'dam_muddati_ornatildi') THEN
    RAISE EXCEPTION 'Avval 33_dam_muddati_va_kurs.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 1. YANGI TARIF QATORI
--    Boshlangʻich qiymati 0 — ya'ni umumiy "chet_el" ishlaydi
--    va hech kimning narxi oʻzgarmaydi.
-- ------------------------------------------------------------
INSERT INTO tariflar (kalit, qiymat, izoh)
VALUES ('qarovchi_chet_el', 0,
        'Chet ellik qarovchi uchun qoʻshimcha. 0 = umumiy "chet_el" qoʻshimchasi ishlatiladi.')
ON CONFLICT (kalit) DO NOTHING;

-- ------------------------------------------------------------
-- 2. NARX_HISOBLA — qarovchiga oʻz qoʻshimchasi
--
--    Tartib (birinchi topilgani ishlaydi):
--      qarovchi  →  tariflar.qarovchi_chet_el  →  tariflar.chet_el
--      bemor     →  bolim_narxlari.chet_el     →  tariflar.chet_el
--      farzand   →  tariflar.chet_el
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION narx_hisobla(
  p_yosh       int,
  p_chet_el    boolean,
  p_roli       shaxs_roli,
  p_bolim_id   smallint DEFAULT NULL,
  p_xona_turi  text     DEFAULT NULL
) RETURNS numeric
LANGUAGE plpgsql STABLE AS $$
DECLARE v numeric; v_kalit text; v_chet numeric;
BEGIN
  IF p_roli = 'qarovchi' THEN
    -- asosiy narx: xona turiniki, boʻlmasa umumiy
    v := NULL;
    IF p_xona_turi IS NOT NULL THEN
      SELECT NULLIF(qarovchi_narxi, 0) INTO v FROM xona_turlari WHERE nomi = p_xona_turi;
    END IF;
    IF v IS NULL THEN
      SELECT qiymat INTO v FROM tariflar WHERE kalit = 'qarovchi';
    END IF;

    -- chet el qoʻshimchasi: qarovchiniki, boʻlmasa umumiy
    v_chet := 0;
    IF p_chet_el THEN
      SELECT NULLIF(qiymat, 0) INTO v_chet FROM tariflar WHERE kalit = 'qarovchi_chet_el';
      IF v_chet IS NULL THEN
        SELECT qiymat INTO v_chet FROM tariflar WHERE kalit = 'chet_el';
      END IF;
    END IF;

    RETURN COALESCE(v, 0) + COALESCE(v_chet, 0);
  END IF;

  -- ---- bemor va farzand ----
  v_kalit := CASE
    WHEN p_yosh <= 5  THEN 'yosh_5'
    WHEN p_yosh <= 10 THEN 'yosh_10'
    WHEN p_yosh <= 15 THEN 'yosh_15'
    ELSE 'kattalar'
  END;

  v := NULL;
  IF p_roli = 'bemor' AND p_bolim_id IS NOT NULL THEN
    SELECT qiymat INTO v FROM bolim_narxlari WHERE bolim_id = p_bolim_id AND kalit = v_kalit;
  END IF;
  IF v IS NULL THEN
    SELECT qiymat INTO v FROM tariflar WHERE kalit = v_kalit;
  END IF;

  v_chet := 0;
  IF p_chet_el THEN
    v_chet := NULL;
    IF p_roli = 'bemor' AND p_bolim_id IS NOT NULL THEN
      SELECT qiymat INTO v_chet FROM bolim_narxlari
       WHERE bolim_id = p_bolim_id AND kalit = 'chet_el';
    END IF;
    IF v_chet IS NULL THEN
      SELECT qiymat INTO v_chet FROM tariflar WHERE kalit = 'chet_el';
    END IF;
  END IF;

  RETURN COALESCE(v, 0) + COALESCE(v_chet, 0);
END $$;

COMMENT ON FUNCTION narx_hisobla(int, boolean, shaxs_roli, smallint, text) IS
  'Bir kurslik narx. Bemorga — boʻlim narxidan, qarovchiga — xona turi narxidan '
  '(boʻlmasa umumiy tarifdan). Chet el qoʻshimchasi uchala rolga ham qoʻshiladi; '
  'qarovchiniki alohida belgilanishi mumkin (tariflar.qarovchi_chet_el, 0 = umumiy).';

-- ------------------------------------------------------------
-- 3. BELGI
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION qarovchi_chet_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

-- ------------------------------------------------------------
-- 4. anon hech narsaga tegmasin
-- ------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 5. TEKSHIRUV
-- ------------------------------------------------------------
SELECT
  CASE WHEN EXISTS (SELECT 1 FROM tariflar WHERE kalit = 'qarovchi_chet_el')
       THEN 'toʻgʻri' ELSE 'XATO' END                         AS "yangi tarif qatori",
  CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              WHERE n.nspname = 'public' AND p.proname = 'narx_hisobla') = 1
       THEN 'toʻgʻri' ELSE 'XATO' END                         AS "narx_hisobla bitta",
  CASE WHEN narx_hisobla(40, true,  'qarovchi'::shaxs_roli)
          - narx_hisobla(40, false, 'qarovchi'::shaxs_roli)
          = (SELECT qiymat FROM tariflar WHERE kalit = 'chet_el')
       THEN 'toʻgʻri' ELSE 'XATO' END                         AS "0 da umumiysi ishlaydi";
