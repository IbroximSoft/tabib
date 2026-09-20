-- ============================================================
--  32_qarovchi_xona_narxi.sql — QAROVCHI NARXI XONA TURIGA
--  QARAB HAM O'ZGARTIRILISHI MUMKIN (masalan "Premium" xona)
--  01..31 dan KEYIN. Idempotent.
--
--  MIJOZ TALABI
--    Qarovchi narxi hozircha bitta umumiy (global) son edi —
--    qaysi xonada yotishidan qat'i nazar bir xil. Endi har bir
--    XONA TURI ("Standart", "Premium", ...) uchun ALOHIDA
--    qarovchi narxi belgilanishi kerak (masalan "Premium"
--    xonadagi qarovchi boshqacha to'lasin).
--
--    Bemorning davolanish narxi (bo'lim/yosh bo'yicha) va
--    farzand narxi bunga tegishli emas — ular avvalgidek qoladi
--    (30_bolim_narxlari.sql'da tasdiqlangan qaror).
--
--  YECHIM
--    xona_turlari.qarovchi_narxi — yangi ustun, DEFAULT 0.
--      0  = ALOHIDA narx yo'q — umumiy (tariflar.qarovchi) ishlatiladi.
--      >0 = shu xona turidagi qarovchilar uchun maxsus narx.
--    Shu sababli MIGRATSIYADAN KEYIN HECH NARSA o'zgarmaydi —
--    hamma xona turi hali ham umumiy narxda qoladi, admin
--    xohlagan turlarga (masalan "Premium"ga) alohida son qo'yadi.
--
--    narx_hisobla()ga yana bitta ixtiyoriy parametr qo'shiladi:
--    p_xona_turi (oxirida, DEFAULT NULL) — signaturasi yana
--    KENGAYADI, eski 3/4 argumentli chaqiruvlar ham ishlayveradi.
--
--    bemor_joylashtir() — endi xonaning TURINI (nafaqat bo'limini)
--    HAR QANDAY rol uchun (bemor/farzand/qarovchi) topadi va
--    narx_hisobla()ga uzatadi. Xona puli (xona_summa) faqat
--    mustaqil bemordan olinishi — O'ZGARMAYDI.
--
--    bemorni_qarovchiga() — bemor qarovchiga aylanganda YANGI
--    qarovchi narxi endi shu xonaning turidan (bor bo'lsa) olinadi.
--
--    qarovchini_bemorga() — O'ZGARMAYDI. U qarovchilik bosqichini
--    yopishda y.summa'ni o'qiydi, bu esa yuqoridagi ikki joyda
--    ALLAQACHON to'g'ri (xona turiga mos) yozib qo'yilgan bo'ladi.
-- ============================================================

-- ------------------------------------------------------------
-- OLDINGI FAYLLAR TEKSHIRUVI
-- ------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname='public' AND p.proname='davr_boshi_tuzatildi') THEN
    RAISE EXCEPTION 'Avval 31_davr_boshi_tuzatish.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 1. XONA TURIGA QARAB QAROVCHI NARXI USTUNI
-- ------------------------------------------------------------
ALTER TABLE xona_turlari ADD COLUMN IF NOT EXISTS qarovchi_narxi numeric(12,0) NOT NULL DEFAULT 0;

-- ------------------------------------------------------------
-- 2. XONA TURI UCHUN QAROVCHI NARXINI O'ZGARTIRISH
--    (dam olish narxi bilan bir xil qoida: faqat super_admin)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION xona_turi_qarovchi_narx(p_turi text, p_narx numeric)
RETURNS numeric LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp AS $$
DECLARE v_eski numeric;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin']::rol_turi[],
                        'qarovchi narxini xona turiga qarab oʻzgartirish');

  IF p_narx IS NULL OR p_narx < 0 THEN
    RAISE EXCEPTION 'Narx manfiy boʻlishi mumkin emas.' USING ERRCODE = 'check_violation';
  END IF;

  SELECT qarovchi_narxi INTO v_eski FROM xona_turlari WHERE nomi = p_turi;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Xona turi topilmadi: %', p_turi USING ERRCODE = 'check_violation';
  END IF;

  UPDATE xona_turlari SET qarovchi_narxi = p_narx WHERE nomi = p_turi;

  INSERT INTO narx_tarixi (tur, nomi, eski, yangi, kim)
  VALUES ('qarovchi_narxi', p_turi, v_eski, p_narx, joriy_fish());

  RETURN p_narx;
END $$;

-- ------------------------------------------------------------
-- 3. NARX_HISOBLA — yangi ixtiyoriy p_xona_turi (oxirida,
--    DEFAULT NULL). Faqat p_roli='qarovchi' bo'lganda va shu
--    xona turida 0dan katta narx borida ishlatiladi — aks holda
--    ESKICHA, umumiy tariflardan (30_bolim_narxlari.sql dagi
--    variantni SUPERSEDE qiladi).
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION narx_hisobla(
  p_yosh int, p_chet_el bool, p_roli shaxs_roli,
  p_bolim_id smallint DEFAULT NULL, p_xona_turi text DEFAULT NULL
) RETURNS numeric LANGUAGE plpgsql STABLE AS $$
DECLARE v numeric; v_kalit text; v_chet numeric;
BEGIN
  IF p_roli = 'qarovchi' THEN
    v := NULL;
    IF p_xona_turi IS NOT NULL THEN
      SELECT NULLIF(qarovchi_narxi, 0) INTO v FROM xona_turlari WHERE nomi = p_xona_turi;
    END IF;
    IF v IS NULL THEN
      SELECT qiymat INTO v FROM tariflar WHERE kalit = 'qarovchi';
    END IF;
    RETURN v;
  END IF;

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

  IF p_chet_el THEN
    v_chet := NULL;
    IF p_roli = 'bemor' AND p_bolim_id IS NOT NULL THEN
      SELECT qiymat INTO v_chet FROM bolim_narxlari WHERE bolim_id = p_bolim_id AND kalit = 'chet_el';
    END IF;
    IF v_chet IS NULL THEN
      SELECT qiymat INTO v_chet FROM tariflar WHERE kalit = 'chet_el';
    END IF;
    v := v + v_chet;
  END IF;

  RETURN v;
END $$;

-- ------------------------------------------------------------
-- 4. BEMOR_JOYLASHTIR — signaturasi O'ZGARMAYDI. Endi xonaning
--    TURI ham (nafaqat bo'limi) topilib narx_hisobla()ga
--    uzatiladi — bemor uchun xona puli hisobi ESKICHA (faqat
--    p_roli='bemor'da, xona bor bo'lsagina) qoladi.
--    (31_davr_boshi_tuzatish.sql dagi variantni SUPERSEDE qiladi.)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION bemor_joylashtir(
  p_familiya text, p_ism text, p_jins jins_turi, p_telefon text,
  p_yosh int, p_chet_el boolean, p_roli shaxs_roli,
  p_koyka int, p_kirish date, p_reja_chiqish date,
  p_oldindan numeric DEFAULT 0, p_asosiy int DEFAULT NULL,
  p_bemor_id int DEFAULT NULL
) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp AS $$
DECLARE
  v_bemor int; v_yotqizish int; v_summa numeric; v_xona_summa numeric := 0;
  v_xona int; v_bolim smallint; v_xona_turi text; v_mavjud int; v_raqam text;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator']::rol_turi[],
                        'bemorni ro''yxatga olish');

  IF p_bemor_id IS NOT NULL THEN
    SELECT id INTO v_bemor FROM bemorlar WHERE id = p_bemor_id;
    IF v_bemor IS NULL THEN
      RAISE EXCEPTION 'Bemor topilmadi (id: %).', p_bemor_id;
    END IF;
  ELSE
    v_raqam := regexp_replace(COALESCE(p_telefon,''), '\D', '', 'g');
    IF p_roli = 'bemor' AND v_raqam <> '' THEN
      SELECT b.id INTO v_mavjud FROM bemorlar b
       WHERE NOT b.hamroh AND b.telefon_raqam = v_raqam LIMIT 1;
      IF v_mavjud IS NOT NULL THEN
        RAISE EXCEPTION 'Bu telefon raqami bilan bemor allaqachon roʻyxatda bor. Uning kartasini oching yoki qayta qabul qiling. (bemor_id: %)', v_mavjud
          USING ERRCODE = 'unique_violation';
      END IF;
    END IF;

    INSERT INTO bemorlar (familiya, ism, jins, telefon, yosh, chet_el, fuqaroligi, hamroh)
    VALUES (p_familiya, p_ism, p_jins, p_telefon, p_yosh, p_chet_el,
            CASE WHEN p_chet_el THEN 'Chet el fuqarosi' ELSE 'O''zbekiston' END,
            p_roli <> 'bemor')
    RETURNING id INTO v_bemor;
  END IF;

  -- ⭐ Xona/bolim/tur — endi HAR QANDAY rol uchun topiladi (qarovchi
  --    narxi ham xona turiga bog'liq bo'lishi mumkin), lekin xona
  --    puli (xona_summa) faqat mustaqil bemordan — O'ZGARMAYDI.
  IF p_koyka IS NOT NULL THEN
    SELECT k.xona_id INTO v_xona FROM koykalar k WHERE k.id = p_koyka;
  END IF;

  IF v_xona IS NOT NULL AND p_roli = 'bemor' THEN
    v_xona_summa := xona_narxi(v_xona);
  END IF;

  IF v_xona IS NOT NULL THEN
    SELECT x.bolim_id, x.turi INTO v_bolim, v_xona_turi FROM xonalar x WHERE x.id = v_xona;
  END IF;

  v_summa := narx_hisobla(p_yosh, p_chet_el, p_roli, v_bolim, v_xona_turi);

  -- ⭐ davr_boshi = kirish sanasi (31_davr_boshi_tuzatish.sql).
  INSERT INTO yotqizishlar (bemor_id, koyka_id, roli, asosiy_id,
                            kirish_sana, reja_chiqish, summa, xona_summa,
                            davr_boshi)
  VALUES (v_bemor, p_koyka, p_roli, p_asosiy,
          p_kirish, p_reja_chiqish, v_summa, v_xona_summa,
          p_kirish)
  RETURNING id INTO v_yotqizish;

  IF p_oldindan > 0 THEN
    PERFORM huquq_tekshir(
      ARRAY['super_admin','buxgalter','administrator']::rol_turi[],
      'oldindan to''lovni kiritish');
    INSERT INTO tolovlar (yotqizish_id, summa, sana, izoh, kim)
    VALUES (v_yotqizish, p_oldindan, p_kirish, 'Oldindan to''lov', joriy_fish());
  END IF;

  RETURN v_yotqizish;
END $$;

-- ------------------------------------------------------------
-- 5. BEMORNI_QAROVCHIGA — signaturasi O'ZGARMAYDI (28_dam_olish.sql
--    bilan bir xil). Faqat YANGI qarovchi narxi endi shu xonaning
--    turidan (bor bo'lsa) olinadi — aks holda umumiy narxdan.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION bemorni_qarovchiga(p_yotqizish int)
RETURNS TABLE (
  bemor_kuni    int,
  bemor_puli    numeric,
  qarovchi_puli numeric
) LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp AS $$
DECLARE
  y yotqizishlar%ROWTYPE;
  v_kurs numeric; v_kun int; v_joriy numeric; v_qarz numeric; v_qarovchi numeric;
  v_xona_turi text;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator']::rol_turi[],
                        'bemorni qarovchiga aylantirish');

  SELECT * INTO y FROM yotqizishlar
   WHERE id = p_yotqizish AND roli = 'bemor' AND holat = 'yotmoqda'
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Bu yozuv asosiy bemor emas yoki allaqachon chiqarilgan.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF y.koyka_id IS NULL THEN
    RAISE EXCEPTION 'Xonasiz yozuvda bu amal ishlamaydi.' USING ERRCODE = 'check_violation';
  END IF;
  IF EXISTS (SELECT 1 FROM yotqizishlar h
              WHERE h.asosiy_id = p_yotqizish AND h.holat = 'yotmoqda') THEN
    RAISE EXCEPTION 'Bu bemorga biriktirilgan hamrohlar bor — avval ularni chiqaring yoki boshqa asosiy bemorga oʻtkazing.'
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT qiymat INTO v_kurs FROM tariflar WHERE kalit = 'kurs_kun';
  v_kun := GREATEST(1, current_date - y.davr_boshi + 1);
  v_joriy := davr_hisob(y.holat_turi, v_kun, y.summa, y.xona_summa, y.dam_kunlik_narx, v_kurs);

  v_qarz := GREATEST(0, COALESCE(y.avvalgi_summa, 0) + v_joriy - tolangan(p_yotqizish));
  IF v_qarz > 0 THEN
    RAISE EXCEPTION 'Bemorni qarovchiga aylantirib boʻlmaydi. Joriy bosqich uchun toʻlanmagan qarz bor: % soʻm.',
      pul_matn(v_qarz)
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT x.turi INTO v_xona_turi
  FROM koykalar k JOIN xonalar x ON x.id = k.xona_id
  WHERE k.id = y.koyka_id;

  v_qarovchi := narx_hisobla(NULL, false, 'qarovchi'::shaxs_roli, NULL, v_xona_turi);

  UPDATE yotqizishlar SET
    roli            = 'qarovchi',
    avvalgi_summa   = COALESCE(y.avvalgi_summa, 0) + v_joriy,
    holat_turi      = 'davolanish',
    davr_boshi      = current_date,
    summa           = v_qarovchi,
    xona_summa      = 0,
    dam_kunlik_narx = NULL,
    izoh = COALESCE(izoh || ' | ', '') ||
      format('Bemor → Qarovchi (%s kun, %s soʻm hisoblandi). Kim: %s',
             v_kun, pul_matn(v_joriy), joriy_fish())
  WHERE id = p_yotqizish;

  RETURN QUERY SELECT v_kun, v_joriy, v_qarovchi;
END $$;

-- ------------------------------------------------------------
-- 6. SOZLAMALAR KO'RINISHI — qarovchi_narxi ham ko'rinsin
--    (28_dam_olish.sql dagi variantni SUPERSEDE qiladi).
-- ------------------------------------------------------------
DROP VIEW IF EXISTS v_xona_narxlari;
CREATE VIEW v_xona_narxlari
WITH (security_invoker = on) AS
SELECT t.nomi                AS turi,
       t.narx,
       t.dam_olish_narxi,
       t.qarovchi_narxi,
       t.tartib,
       count(DISTINCT x.id)  AS xona_soni,
       count(k.id)           AS koyka_soni,
       string_agg(DISTINCT x.raqam, ', ' ORDER BY x.raqam) AS xonalar
FROM xona_turlari t
  LEFT JOIN xonalar x  ON x.turi = t.nomi
  LEFT JOIN koykalar k ON k.xona_id = x.id
GROUP BY t.nomi, t.narx, t.dam_olish_narxi, t.qarovchi_narxi, t.tartib
ORDER BY t.tartib, t.nomi;

-- ------------------------------------------------------------
-- 7. BELGI FUNKSIYASI (07_tekshirish.sql shu orqali biladi)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION qarovchi_xona_narxi_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

-- ------------------------------------------------------------
-- 8. anon hech narsaga tegmasin
-- ------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 9. TEKSHIRUV
-- ------------------------------------------------------------
SELECT
  CASE WHEN EXISTS (SELECT 1 FROM information_schema.columns
                      WHERE table_schema='public' AND table_name='xona_turlari'
                        AND column_name='qarovchi_narxi')
       THEN 'toʻgʻri' ELSE 'XATO' END AS "qarovchi_narxi ustuni",
  CASE WHEN EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                      WHERE n.nspname='public' AND p.proname='xona_turi_qarovchi_narx')
       THEN 'toʻgʻri' ELSE 'XATO' END AS "xona_turi_qarovchi_narx()",
  CASE WHEN EXISTS (SELECT 1 FROM information_schema.columns
                      WHERE table_schema='public' AND table_name='v_xona_narxlari'
                        AND column_name='qarovchi_narxi')
       THEN 'toʻgʻri' ELSE 'XATO' END AS "koʻrinishda ustun bor",
  CASE WHEN EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                      WHERE n.nspname='public' AND p.proname='qarovchi_xona_narxi_ornatildi')
       THEN 'toʻgʻri' ELSE 'XATO' END AS "migratsiya belgisi";
