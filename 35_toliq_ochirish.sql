-- ============================================================
--  35_toliq_ochirish.sql — YOZUVNI BUTUNLAY OʻCHIRISH
--  01 … 34 dan KEYIN ishga tushiriladi. Idempotent.
--
--  MUAMMO
--    bemor_ochir() (26-fayl) toʻlovi bor yozuvni oʻchirmaydi —
--    "bekor" deb belgilaydi. Bu kassa hisobotini saqlash uchun
--    ataylab shunday qilingan edi, lekin natijada:
--      · "Hammasi" filtrida bekor yozuvlar turaveradi;
--      · oʻsha odamni qayta yozmoqchi boʻlsangiz "bu raqam band"
--        deb chiqadi — chunki bemor kartasi bazada qolgan;
--      · xato kiritilgan yozuvdan butunlay qutulib boʻlmaydi.
--
--  YECHIM — bemor_butunlay_ochir()
--    Yozuvni toʻlovlari bilan birga BAZADAN OʻCHIRADI:
--      tolovlar → bronlar bogʻlanishi → yotqizishlar (hamrohlari
--      bilan) → boshqa yozuvi qolmagan bemor kartasi.
--    Shundan keyin telefon raqami boʻshaydi va odam yangidan
--    yoziladi.
--
--  ⚠️  PUL HISOBOTI OʻZGARADI
--    Oʻchirilgan toʻlovlar kassa va hisobotlardan ham yoʻqoladi
--    — oʻsha kunning tushumi kamayadi. Shuning uchun:
--      · faqat super_admin qila oladi;
--      · sabab yozish SHART;
--      · oʻchirishdan oldin yozuvning TOʻLIQ NUSXASI
--        (yotqizish + hamrohlar + hamma toʻlovlar) JSON holida
--        "ochirilgan_yozuvlar" jadvaliga koʻchiriladi.
--    Ya'ni pul tarixi yoʻqolmaydi — hisobotdan chiqadi, lekin
--    kim, qachon, nega oʻchirgani va qancha summa ekani yozilib
--    qoladi.
--
--  bemor_ochir() OʻZGARMAYDI — kundalik ish uchun oʻsha xavfsiz
--  yoʻl qoladi (toʻlovsiz yozuv oʻchadi, toʻlovlisi bekor
--  qilinadi). Bu yangi funksiya faqat "butunlay yoʻqotish"
--  kerak boʻlganda ishlatiladi.
-- ============================================================

-- ------------------------------------------------------------
-- OLDINGI FAYL TEKSHIRUVI
-- ------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'bemor_ochir') THEN
    RAISE EXCEPTION 'Avval 26_tahrir_ochirish.sql faylini ishga tushiring.';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 1. OʻCHIRILGANLAR DAFTARI
--    Oʻchirilgan yozuvning toʻliq nusxasi shu yerda qoladi.
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ochirilgan_yozuvlar (
  id            serial PRIMARY KEY,
  yotqizish_id  int         NOT NULL,   -- eski raqami (endi FK emas)
  fish          text        NOT NULL,
  telefon       text,
  kirish_sana   date,
  holat         text,
  yozuv_soni    int         NOT NULL DEFAULT 1,  -- hamrohlari bilan
  tolov_soni    int         NOT NULL DEFAULT 0,
  tolov_summa   numeric(12,0) NOT NULL DEFAULT 0,
  sabab         text        NOT NULL,
  malumot       jsonb       NOT NULL,   -- toʻliq nusxa
  kim           text,
  ochirilgan    timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE ochirilgan_yozuvlar IS
  'Butunlay oʻchirilgan bemor yozuvlarining nusxasi. Hisobotdan chiqqan '
  'toʻlovlar shu yerda saqlanib qoladi — kim, qachon, nega oʻchirgani bilan.';

CREATE INDEX IF NOT EXISTS idx_ochirilgan_vaqt ON ochirilgan_yozuvlar (ochirilgan DESC);

ALTER TABLE ochirilgan_yozuvlar ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS korish ON ochirilgan_yozuvlar;
CREATE POLICY korish ON ochirilgan_yozuvlar FOR SELECT
  USING (joriy_rol() IN ('super_admin', 'buxgalter'));

-- ------------------------------------------------------------
-- 2. BUTUNLAY OʻCHIRISH
-- ------------------------------------------------------------
DROP FUNCTION IF EXISTS bemor_butunlay_ochir(int, text);

CREATE FUNCTION bemor_butunlay_ochir(p_yotqizish int, p_sabab text)
RETURNS TABLE (yozuv_soni int, tolov_soni int, tolov_summa numeric, xabar text)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp AS $$
DECLARE
  v_fish text; v_tel text; v_kirish date; v_holat text;
  v_guruh int[]; v_bemorlar int[];
  v_yozuv int; v_tsoni int; v_tsumma numeric;
  v_nusxa jsonb; v_kartalar int;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin']::rol_turi[],
                        'bemor yozuvini butunlay oʻchirish');

  IF COALESCE(btrim(p_sabab), '') = '' THEN
    RAISE EXCEPTION 'Butunlay oʻchirish uchun sabab yozilishi shart.'
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT b.familiya || ' ' || b.ism, b.telefon, y.kirish_sana, y.holat::text
    INTO v_fish, v_tel, v_kirish, v_holat
    FROM yotqizishlar y JOIN bemorlar b ON b.id = y.bemor_id
   WHERE y.id = p_yotqizish;

  IF v_fish IS NULL THEN
    RAISE EXCEPTION 'Bemor yozuvi topilmadi.' USING ERRCODE = 'no_data_found';
  END IF;

  -- Shu yozuv + unga biriktirilgan hamrohlar
  SELECT array_agg(y.id) INTO v_guruh
    FROM yotqizishlar y
   WHERE y.id = p_yotqizish OR y.asosiy_id = p_yotqizish;
  v_yozuv := cardinality(v_guruh);

  SELECT count(*), COALESCE(sum(abs(t.summa)), 0) INTO v_tsoni, v_tsumma
    FROM tolovlar t WHERE t.yotqizish_id = ANY(v_guruh);

  SELECT array_agg(DISTINCT y.bemor_id) INTO v_bemorlar
    FROM yotqizishlar y WHERE y.id = ANY(v_guruh);

  -- ---- TOʻLIQ NUSXA (oʻchirishdan OLDIN) ----
  SELECT jsonb_build_object(
           'yotqizishlar', (SELECT COALESCE(jsonb_agg(to_jsonb(y)), '[]'::jsonb)
                              FROM yotqizishlar y WHERE y.id = ANY(v_guruh)),
           'bemorlar',     (SELECT COALESCE(jsonb_agg(to_jsonb(b)), '[]'::jsonb)
                              FROM bemorlar b WHERE b.id = ANY(v_bemorlar)),
           'tolovlar',     (SELECT COALESCE(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
                              FROM tolovlar t WHERE t.yotqizish_id = ANY(v_guruh)),
           'bronlar',      (SELECT COALESCE(jsonb_agg(to_jsonb(br)), '[]'::jsonb)
                              FROM bronlar br WHERE br.yotqizish_id = ANY(v_guruh))
         ) INTO v_nusxa;

  INSERT INTO ochirilgan_yozuvlar
    (yotqizish_id, fish, telefon, kirish_sana, holat,
     yozuv_soni, tolov_soni, tolov_summa, sabab, malumot, kim)
  VALUES
    (p_yotqizish, v_fish, v_tel, v_kirish, v_holat,
     v_yozuv, v_tsoni, v_tsumma, btrim(p_sabab), v_nusxa, joriy_fish());

  -- ---- OʻCHIRISH ----
  -- Bron bu yozuvga bogʻlangan boʻlsa, u yana ochiq boʻlsin
  UPDATE bronlar
     SET yotqizish_id = NULL,
         holat = CASE WHEN holat = 'qabul_qilindi' THEN 'kutilmoqda'::bron_holati
                      ELSE holat END
   WHERE yotqizish_id = ANY(v_guruh);

  DELETE FROM tolovlar WHERE yotqizish_id = ANY(v_guruh);

  -- avval hamrohlar (ular asosiyga bogʻlangan), keyin asosiysi
  DELETE FROM yotqizishlar WHERE asosiy_id = p_yotqizish;
  DELETE FROM yotqizishlar WHERE id = p_yotqizish;

  -- Boshqa yozuvi ham, broni ham qolmagan bemor kartasi oʻchadi —
  -- shundan keyin telefon raqami boʻshaydi
  DELETE FROM bemorlar b
   WHERE b.id = ANY(v_bemorlar)
     AND NOT EXISTS (SELECT 1 FROM yotqizishlar y WHERE y.bemor_id = b.id)
     AND NOT EXISTS (SELECT 1 FROM bronlar br WHERE br.bemor_id = b.id);
  GET DIAGNOSTICS v_kartalar = ROW_COUNT;

  RETURN QUERY SELECT v_yozuv, v_tsoni, v_tsumma,
    format('%s butunlay oʻchirildi — %s ta yozuv%s.%s',
           v_fish, v_yozuv,
           CASE WHEN v_tsoni > 0
                THEN format(', %s ta toʻlov (%s soʻm) hisobotdan chiqdi',
                            v_tsoni, pul_matn(v_tsumma))
                ELSE '' END,
           CASE WHEN v_kartalar > 0
                THEN ' Telefon raqami boʻshadi — endi yangidan yozish mumkin.'
                ELSE ' Bemor kartasi bazada qoldi — unda boshqa yozuvlar bor.' END);
END $$;

COMMENT ON FUNCTION bemor_butunlay_ochir(int, text) IS
  'Yozuvni toʻlovlari bilan bazadan butunlay oʻchiradi (faqat super_admin). '
  'Oʻchirishdan oldin toʻliq nusxa ochirilgan_yozuvlar jadvaliga koʻchiriladi.';

-- ------------------------------------------------------------
-- 3. OʻCHIRILGANLAR ROʻYXATI (koʻrish uchun)
-- ------------------------------------------------------------
DROP VIEW IF EXISTS v_ochirilganlar;
CREATE VIEW v_ochirilganlar
WITH (security_invoker = on) AS
SELECT id, yotqizish_id, fish, telefon, kirish_sana, holat,
       yozuv_soni, tolov_soni, tolov_summa, sabab, kim, ochirilgan
FROM ochirilgan_yozuvlar
ORDER BY ochirilgan DESC;

-- ------------------------------------------------------------
-- 4. BELGI
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION butunlay_ochirish_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

-- ------------------------------------------------------------
-- 5. anon hech narsaga tegmasin
-- ------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 6. TEKSHIRUV
-- ------------------------------------------------------------
SELECT
  CASE WHEN to_regclass('public.ochirilgan_yozuvlar') IS NOT NULL
       THEN 'toʻgʻri' ELSE 'XATO' END                       AS "daftar jadvali",
  CASE WHEN EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                     WHERE n.nspname = 'public' AND p.proname = 'bemor_butunlay_ochir')
       THEN 'toʻgʻri' ELSE 'XATO' END                       AS "funksiya",
  CASE WHEN EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                     WHERE n.nspname = 'public' AND p.proname = 'bemor_ochir')
       THEN 'toʻgʻri' ELSE 'XATO' END                       AS "eski yoʻl saqlandi";
