-- ============================================================
--  33_dam_muddati_va_kurs.sql
--  01 … 32 dan KEYIN ishga tushiriladi. Idempotent.
--
--  UCHTA TALAB + IKKITA JIDDIY XATO TUZATILADI
--
--  1. DAM OLISH MUDDATI
--     Dam olishga oʻtkazishda "qachongacha" deb reja sanasi
--     belgilanadi (yangi ustun: dam_tugash). Bosh sahifa oʻsha
--     kuni — xuddi "bugun ketadigan bemorlar" kabi — ogohlantirib
--     turadi.
--
--  2. CHIQARMASDAN YANGI KURS BOSHLASH
--     Endi holat_ozgartir() ga sana beriladi:
--       p_sana   — yangi bosqich qaysi kundan boshlanadi
--       p_tugash — dam olish rejadagi tugash sanasi
--       p_reja   — yangi kursning rejadagi chiqish sanasi
--     Shu bilan bemorni CHIQARIB, qayta roʻyxatga olish kerak
--     emas — ikkinchi, uchinchi kurs shu yozuvning oʻzida davom
--     etadi. (Chiqarib qayta olish ikkita bir xil yozuv hosil
--     qilardi: biri "yotmoqda", biri "chiqdi" — mana shuning
--     sababi shu edi.)
--     Kursning nechanchi ekani ham yoziladi: kurs_raqam.
--
--  3. CHET EL FUQAROSI QAROVCHI
--     narx_hisobla() qarovchi uchun narxni topgach DARROV
--     qaytarib yuborardi — chet el qoʻshimchasi qarovchiga
--     hech qachon qoʻshilmas edi. Endi qoʻshiladi (qoʻshimcha
--     miqdori — oʻsha "chet_el" tarifi, Sozlamalardan
--     oʻzgartiriladi).
--
--  TUZATILADIGAN XATOLAR
--
--  A. BIR KUN IKKI MARTA HISOBLANARDI
--     holat_ozgartir() eski bosqichni BUGUNNI HAM QOʻSHIB
--     (kun = bugun - davr_boshi + 1) hisoblardi, yangi bosqich
--     esa yana BUGUNDAN boshlanardi. Yaʼni oʻtish kuni ikkala
--     bosqichga ham yozilardi — bemor bir kun uchun ikki marta
--     toʻlardi. Endi eski bosqich yangi bosqich boshlanishidan
--     BIR KUN OLDIN yopiladi (kun = p_sana - davr_boshi).
--
--  B. YANGI KURSDA XONA PULI YOʻQOLARDI
--     Davolanishga qaytganda xona_summa = 0 qilib yozilardi.
--     Natijada Lyuks yoki Premium xonada yotgan bemor ikkinchi
--     kursda xona uchun umuman toʻlamasdi. Endi xona puli
--     xona turidan qayta olinadi.
--     DIQQAT: bu bemorning II va keyingi kurslari narxini
--     OSHIRADI — chunki avval notoʻgʻri kam hisoblanayotgan edi.
--
--  Eski hisoblangan (allaqachon muzlagan) summalarga tegilmaydi.
-- ============================================================

-- ------------------------------------------------------------
-- OLDINGI FAYLLAR TEKSHIRUVI
-- ------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                  WHERE table_name = 'xona_turlari' AND column_name = 'qarovchi_narxi') THEN
    RAISE EXCEPTION 'Avval 32_qarovchi_xona_narxi.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                  WHERE table_name = 'yotqizishlar' AND column_name = 'holat_turi') THEN
    RAISE EXCEPTION 'Avval 28_dam_olish.sql faylini ishga tushiring.';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 1. YANGI USTUNLAR
-- ------------------------------------------------------------
ALTER TABLE yotqizishlar ADD COLUMN IF NOT EXISTS dam_tugash date;
ALTER TABLE yotqizishlar ADD COLUMN IF NOT EXISTS kurs_raqam smallint NOT NULL DEFAULT 1;

COMMENT ON COLUMN yotqizishlar.dam_tugash IS
  'Dam olish rejadagi tugash sanasi. Faqat holat_turi=''dam_olish'' da toʻladi. '
  'Bosh sahifadagi ogohlantirish shunga qaraydi.';
COMMENT ON COLUMN yotqizishlar.kurs_raqam IS
  'Nechanchi davolanish kursi: 1, 2, 3 … Har safar davolanishga qaytganda oshadi.';

-- ------------------------------------------------------------
-- 2. NARX_HISOBLA — chet el qoʻshimchasi qarovchiga ham
--
--    Eski 3 va 4 argumentli variantlar olib tashlanadi: ular
--    bazada qolib ketgan edi va 3 ta argument bilan chaqirilsa
--    PostgreSQL aynan oʻshalarni tanlab, boʻlim narxini ham,
--    xona turi narxini ham eʼtiborsiz qoldirardi.
--    Olib tashlangach, har qanday chaqiruv shu yagona
--    funksiyaga tushadi (qolgan argumentlar DEFAULT NULL).
-- ------------------------------------------------------------
DROP FUNCTION IF EXISTS narx_hisobla(int, boolean, shaxs_roli);
DROP FUNCTION IF EXISTS narx_hisobla(int, boolean, shaxs_roli, smallint);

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
  -- chet el qoʻshimchasi hamma rol uchun bir xil manbadan olinadi
  v_chet := NULL;
  IF p_chet_el THEN
    IF p_roli = 'bemor' AND p_bolim_id IS NOT NULL THEN
      SELECT qiymat INTO v_chet FROM bolim_narxlari
       WHERE bolim_id = p_bolim_id AND kalit = 'chet_el';
    END IF;
    IF v_chet IS NULL THEN
      SELECT qiymat INTO v_chet FROM tariflar WHERE kalit = 'chet_el';
    END IF;
    v_chet := COALESCE(v_chet, 0);
  END IF;

  IF p_roli = 'qarovchi' THEN
    v := NULL;
    IF p_xona_turi IS NOT NULL THEN
      SELECT NULLIF(qarovchi_narxi, 0) INTO v FROM xona_turlari WHERE nomi = p_xona_turi;
    END IF;
    IF v IS NULL THEN
      SELECT qiymat INTO v FROM tariflar WHERE kalit = 'qarovchi';
    END IF;
    -- YANGI: chet el fuqarosi boʻlgan qarovchiga ham qoʻshimcha
    RETURN COALESCE(v, 0) + COALESCE(v_chet, 0);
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

  RETURN COALESCE(v, 0) + COALESCE(v_chet, 0);
END $$;

COMMENT ON FUNCTION narx_hisobla(int, boolean, shaxs_roli, smallint, text) IS
  'Bir kurslik narx. Bemorga — boʻlim narxidan, qarovchiga — xona turi narxidan '
  '(boʻlmasa umumiy tarifdan). Chet el qoʻshimchasi UCHALA rolga ham qoʻshiladi.';

-- ------------------------------------------------------------
-- 3. HOLAT_OZGARTIR — sana bilan
--
--    Eski 2 argumentli variant olib tashlanadi, aks holda dastur
--    2 ta argument bilan chaqirganda aynan oʻsha eskisi ishlab
--    ketaveradi.  Dastur argumentlarni NOMI boʻyicha yuboradi,
--    shuning uchun qoʻshimcha argumentlar berilmasa DEFAULT
--    qiymatlari ishlaydi.
-- ------------------------------------------------------------
DROP FUNCTION IF EXISTS holat_ozgartir(int, text);
DROP FUNCTION IF EXISTS holat_ozgartir(int, text, date, date, date);

CREATE FUNCTION holat_ozgartir(
  p_yotqizish   int,
  p_yangi_holat text,
  p_sana        date DEFAULT NULL,   -- yangi bosqich qaysi kundan
  p_tugash      date DEFAULT NULL,   -- dam olish rejadagi tugashi
  p_reja        date DEFAULT NULL    -- yangi kurs rejadagi chiqishi
) RETURNS TABLE (
  yakunlangan_kun   int,
  yakunlangan_summa numeric,
  yangi_holat       text,
  yangi_summa       numeric,
  kurs_raqam        int,
  dam_tugash        date,
  reja_chiqish      date
) LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp AS $$
DECLARE
  y yotqizishlar%ROWTYPE;
  v_kurs numeric; v_kun int; v_joriy numeric; v_qarz numeric;
  v_sana date; v_yangi_summa numeric := 0; v_yangi_xona numeric := 0;
  v_yangi_dam_kunlik numeric; v_yosh int; v_chet boolean;
  v_bolim smallint; v_turi text; v_xona int;
  v_raqam smallint; v_tugash date; v_reja date;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator','buxgalter']::rol_turi[],
                        'davolanish/dam olish holatini oʻzgartirish');

  IF p_yangi_holat NOT IN ('davolanish','dam_olish') THEN
    RAISE EXCEPTION 'Holat notoʻgʻri: %', p_yangi_holat USING ERRCODE = 'check_violation';
  END IF;

  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Yotqizish topilmadi.' USING ERRCODE = 'check_violation';
  END IF;
  IF y.holat <> 'yotmoqda' THEN
    RAISE EXCEPTION 'Bemor allaqachon chiqarilgan yoki bekor qilingan.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF y.roli <> 'bemor' THEN
    RAISE EXCEPTION 'Bu amal faqat asosiy bemorga qoʻllanadi (hamroh/qarovchiga emas).'
      USING ERRCODE = 'check_violation';
  END IF;
  IF y.koyka_id IS NULL THEN
    RAISE EXCEPTION 'Xonasiz yozuvda holatni oʻzgartirib boʻlmaydi.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF y.holat_turi = p_yangi_holat AND p_yangi_holat = 'dam_olish' THEN
    RAISE EXCEPTION 'Bemor allaqachon dam olmoqda.' USING ERRCODE = 'check_violation';
  END IF;

  -- ---- sana tekshiruvlari ----
  v_sana := COALESCE(p_sana, current_date);
  IF v_sana > current_date THEN
    RAISE EXCEPTION 'Boshlanish sanasi kelajakda boʻlishi mumkin emas.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_sana < y.davr_boshi THEN
    RAISE EXCEPTION 'Boshlanish sanasi joriy bosqich boshlangan kundan (%) oldin boʻlmaydi.',
      to_char(y.davr_boshi, 'DD.MM.YYYY') USING ERRCODE = 'check_violation';
  END IF;

  -- ---- eski bosqichni YANGI BOSQICHDAN BIR KUN OLDIN yopamiz ----
  -- (avval bugungi kun ham qoʻshib hisoblanar, yangi bosqich esa
  --  yana oʻsha kundan boshlanar edi — bir kun ikki marta ketardi)
  SELECT qiymat INTO v_kurs FROM tariflar WHERE kalit = 'kurs_kun';
  v_kun := GREATEST(0, v_sana - y.davr_boshi);
  v_joriy := davr_hisob(y.holat_turi, v_kun, y.summa, y.xona_summa,
                        y.dam_kunlik_narx, v_kurs);

  -- ⭐ ASOSIY QOIDA: qarz turib bosqich almashtirilmaydi.
  v_qarz := GREATEST(0, COALESCE(y.avvalgi_summa, 0) + v_joriy - tolangan(p_yotqizish));
  IF v_qarz > 0 THEN
    RAISE EXCEPTION 'Holatni oʻzgartirib boʻlmaydi. Joriy bosqich (%, % kun) uchun toʻlanmagan qarz bor: % soʻm. Avval toʻlovni qabul qiling.',
      CASE y.holat_turi WHEN 'dam_olish' THEN 'dam olish' ELSE 'davolanish' END,
      v_kun, pul_matn(v_qarz)
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT x.bolim_id, x.turi, x.id INTO v_bolim, v_turi, v_xona
  FROM koykalar k JOIN xonalar x ON x.id = k.xona_id
  WHERE k.id = y.koyka_id;

  v_raqam  := y.kurs_raqam;
  v_tugash := NULL;
  v_reja   := y.reja_chiqish;

  IF p_yangi_holat = 'davolanish' THEN
    SELECT bemor_yoshi(b), b.chet_el INTO v_yosh, v_chet
    FROM bemorlar b WHERE b.id = y.bemor_id;

    v_yangi_summa := narx_hisobla(v_yosh, v_chet, 'bemor'::shaxs_roli, v_bolim, v_turi);
    -- XATO TUZATILDI: xona puli 0 qilib yozilardi — Lyuks/Premium
    -- xonada yotgan bemor II kursda xona uchun toʻlamay qolardi
    v_yangi_xona  := COALESCE(xona_narxi(v_xona), 0);
    v_yangi_dam_kunlik := NULL;
    v_raqam := y.kurs_raqam + 1;

    IF p_reja IS NOT NULL THEN
      IF p_reja <= v_sana THEN
        RAISE EXCEPTION 'Rejadagi chiqish sanasi kurs boshlangan kundan keyin boʻlishi kerak.'
          USING ERRCODE = 'check_violation';
      END IF;
      v_reja := p_reja;
    END IF;
  ELSE
    SELECT t.dam_olish_narxi INTO v_yangi_dam_kunlik
    FROM xona_turlari t WHERE t.nomi = v_turi;
    IF COALESCE(v_yangi_dam_kunlik, 0) <= 0 THEN
      RAISE EXCEPTION 'Bu xona turi ("%") uchun kunlik dam olish narxi belgilanmagan. Sozlamalardan kiriting.',
        v_turi USING ERRCODE = 'check_violation';
    END IF;
    v_yangi_summa := 0;
    v_yangi_xona  := 0;

    IF p_tugash IS NOT NULL THEN
      IF p_tugash < v_sana THEN
        RAISE EXCEPTION 'Dam olish tugash sanasi boshlanish sanasidan oldin boʻlmaydi.'
          USING ERRCODE = 'check_violation';
      END IF;
      v_tugash := p_tugash;
    END IF;
  END IF;

  UPDATE yotqizishlar SET
    avvalgi_summa   = COALESCE(y.avvalgi_summa, 0) + v_joriy,
    holat_turi      = p_yangi_holat,
    davr_boshi      = v_sana,
    summa           = v_yangi_summa,
    xona_summa      = v_yangi_xona,
    dam_kunlik_narx = v_yangi_dam_kunlik,
    dam_tugash      = v_tugash,
    kurs_raqam      = v_raqam,
    reja_chiqish    = v_reja,
    izoh = COALESCE(izoh || ' | ', '') ||
      format('%s (%s kun) yakunlandi — %s soʻm. %s %s dan. Kim: %s',
             CASE y.holat_turi WHEN 'dam_olish' THEN 'Dam olish' ELSE 'Davolanish' END,
             v_kun, pul_matn(v_joriy),
             CASE p_yangi_holat WHEN 'dam_olish' THEN 'Dam olish'
                                ELSE v_raqam || '-kurs' END,
             to_char(v_sana, 'DD.MM.YYYY'), joriy_fish())
  WHERE id = p_yotqizish;

  RETURN QUERY SELECT v_kun, v_joriy, p_yangi_holat, v_yangi_summa + v_yangi_xona,
                      v_raqam::int, v_tugash, v_reja;
END $$;

COMMENT ON FUNCTION holat_ozgartir(int, text, date, date, date) IS
  'Davolanish ⇄ dam olish. Eski bosqich yangi bosqichdan bir kun oldin yopiladi '
  '(oʻtish kuni ikki marta hisoblanmaydi). Davolanishga qaytish = YANGI KURS: '
  'kurs_raqam oshadi, xona puli qayta olinadi, rejadagi chiqish sanasi yangilanadi.';

-- ------------------------------------------------------------
-- 4. KOʻRINISHGA YANGI USTUNLAR
--    v_yotqizishlar ni 08, 10, 16, 28 fayllar qayta yaratadi —
--    shuning uchun uni qaytadan yozmaymiz, hozirgi taʼrifining
--    oxiriga ikkita ustun qoʻshib qoʻyamiz.
-- ------------------------------------------------------------
DO $$
DECLARE v_def text;
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns
              WHERE table_name = 'v_yotqizishlar' AND column_name = 'dam_tugash') THEN
    RAISE NOTICE 'v_yotqizishlar allaqachon yangilangan.';
    RETURN;
  END IF;

  v_def := pg_get_viewdef('v_yotqizishlar'::regclass, true);
  IF position('y.tashxis' in v_def) = 0 THEN
    RAISE EXCEPTION 'v_yotqizishlar taʼrifi kutilganidek emas — 28_dam_olish.sql ishga tushganini tekshiring.';
  END IF;

  v_def := replace(v_def, 'y.tashxis', 'y.tashxis,'
                   || E'\n    y.dam_tugash,'
                   || E'\n    y.kurs_raqam');

  EXECUTE 'CREATE OR REPLACE VIEW v_yotqizishlar WITH (security_invoker = on) AS ' || v_def;
END $$;

-- ------------------------------------------------------------
-- 5. BELGI
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION dam_muddati_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

-- ------------------------------------------------------------
-- 6. anon hech narsaga tegmasin
-- ------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 7. TEKSHIRUV
-- ------------------------------------------------------------
SELECT
  CASE WHEN (SELECT count(*) FROM information_schema.columns
              WHERE table_name='yotqizishlar' AND column_name IN ('dam_tugash','kurs_raqam')) = 2
       THEN 'toʻgʻri' ELSE 'XATO' END                          AS "2 ta yangi ustun",
  CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
              WHERE n.nspname='public' AND p.proname='narx_hisobla') = 1
       THEN 'toʻgʻri' ELSE 'XATO' END                          AS "narx_hisobla bitta",
  CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
              WHERE n.nspname='public' AND p.proname='holat_ozgartir') = 1
       THEN 'toʻgʻri' ELSE 'XATO' END                          AS "holat_ozgartir bitta",
  CASE WHEN EXISTS (SELECT 1 FROM information_schema.columns
                     WHERE table_name='v_yotqizishlar' AND column_name='dam_tugash')
       THEN 'toʻgʻri' ELSE 'XATO' END                          AS "koʻrinish yangilandi",
  CASE WHEN narx_hisobla(40, true, 'qarovchi'::shaxs_roli)
          > narx_hisobla(40, false, 'qarovchi'::shaxs_roli)
       THEN 'toʻgʻri' ELSE 'XATO' END                          AS "chet el qarovchiga qoʻshildi";
