-- ============================================================
--  36_sutka_hisobi.sql — KUN EMAS, 24 SOATLIK SUTKA
--  01 … 35 dan KEYIN ishga tushiriladi. Idempotent.
--
--  MUAMMO
--    Hisob KALENDAR KUNLARI boʻyicha edi: "bugun − kelgan sana + 1".
--    20.09 soat 19:00 da kelgan bemor shu zahoti 1 kun, yarim
--    tundan keyin esa 2 kun toʻlardi — 5 soat yotib ikki kun.
--
--  MIJOZ QARORI — 24 SOATLIK SUTKA (sanatoriy/mehmonxonadagidek)
--    Sutka bemor KELGAN SOATIDAN boshlanadi va 24 soat davom
--    etadi. Boshlangan sutka toʻliq hisoblanadi.
--
--      Kelgan:  20.09 19:00       1-sutka: 20.09 19:00 → 21.09 19:00
--      Ketgan:  22.09 10:00       2-sutka: 21.09 19:00 → 22.09 19:00
--      = 39 soat = 2 sutka        (avval: 3 kun)
--
--  BOSQICH ALMASHGANDA (dam olish, yangi kurs, qarovchi ⇄ bemor)
--    Yangi bosqich sutka CHEGARASIDA boshlanadi — ya'ni tanlangan
--    kuni, bemor kelgan soatda. Hozir ketayotgan sutka eski
--    bosqichda qoladi. Shuning uchun hech bir soat ikki marta
--    hisoblanmaydi va oraliqda "bepul" soat ham qolmaydi.
--      Kelgan 20.09 19:00, 22.09 kuni dam olishga oʻtdi →
--      davolanish: 20.09 19:00 → 22.09 19:00 (2 sutka),
--      dam olish:  22.09 19:00 dan.
--
--  ⭐ HOZIR YOTGAN BEMORLAR — HISOBI OʻZGARMAYDI
--    Ularning kelgan vaqti va joriy bosqichi boshlangan vaqti
--    OʻSHA KUNNING 00:00 i deb yoziladi. Yarim tundan boshlangan
--    24 soatlik sutka kalendar kuni bilan aynan bir xil sanaladi
--    — ya'ni ularning summasi bir soʻmga ham oʻzgarmaydi.
--    Faylning oxirida buni tekshiradigan qator bor.
--    Chiqib ketganlar muzlatilgan — ularga umuman tegilmaydi.
--
--  YANGI BEMORLAR
--    Shu kuni roʻyxatga olinsa — kelgan vaqti = kiritilgan
--    soniya. Orqa sana bilan kiritilsa — oʻsha kunning 00:00 i
--    (avvalgidek). Aniq soatni roʻyxatga olish oynasida
--    "Kelgan vaqti" maydonidan qoʻyish mumkin — kirish_vaqti_yoz().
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
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                  WHERE table_name = 'yotqizishlar' AND column_name = 'davr_boshi') THEN
    RAISE EXCEPTION 'Avval 28_dam_olish.sql faylini ishga tushiring.';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 0. TEKSHIRUV UCHUN: HOZIRGI HISOBNI ESLAB QOLAMIZ
--    Fayl oxirida yangi hisob bilan solishtiriladi.
--    Faqat birinchi ishga tushishda (keyingilarida ustunlar bor).
-- ------------------------------------------------------------
--    Oddiy (vaqtinchalik emas) jadval: Supabase SQL Editor buyruqlarni
--    turli ulanishlarda bajarishi mumkin, TEMP jadval esa faqat bitta
--    ulanishda koʻrinadi. Fayl oxirida oʻchiriladi.
DROP TABLE IF EXISTS public._sutka_oldin;
CREATE TABLE public._sutka_oldin AS
SELECT y.id, hisob(y.id) AS hisob
FROM yotqizishlar y
WHERE y.holat = 'yotmoqda'
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns
                   WHERE table_name = 'yotqizishlar' AND column_name = 'kirish_vaqti');

-- ------------------------------------------------------------
-- 1. ANIQ VAQT USTUNLARI
-- ------------------------------------------------------------
ALTER TABLE yotqizishlar ADD COLUMN IF NOT EXISTS kirish_vaqti     timestamptz;
ALTER TABLE yotqizishlar ADD COLUMN IF NOT EXISTS davr_boshi_vaqti timestamptz;

COMMENT ON COLUMN yotqizishlar.kirish_vaqti IS
  'Bemor kelgan aniq vaqt. Sutkalar shundan boshlab 24 soatdan sanaladi.';
COMMENT ON COLUMN yotqizishlar.davr_boshi_vaqti IS
  'Joriy bosqich (davolanish/dam olish/qarovchi) boshlangan aniq vaqt — '
  'doim sutka chegarasiga tushadi. davr_boshi (sana) shundan olinadi.';

-- Mavjud yozuvlar: oʻsha kunning 00:00 i (Toshkent) — hisob oʻzgarmasin
-- kirish_vaqt (soat ustuni) ham shunga tenglashadi: u avval yozuv
-- kiritilgan UTC soatini saqlardi (Toshkentdan 5 soat farq bilan) va
-- hisobda ishlatilmasdi. Endi kartada "hisob shu soatdan" deb chiqadi.
UPDATE yotqizishlar
   SET kirish_vaqti = kirish_sana::timestamp AT TIME ZONE 'Asia/Tashkent',
       kirish_vaqt  = time '00:00'
 WHERE kirish_vaqti IS NULL;

UPDATE yotqizishlar
   SET davr_boshi_vaqti = COALESCE(davr_boshi, kirish_sana)::timestamp AT TIME ZONE 'Asia/Tashkent'
 WHERE davr_boshi_vaqti IS NULL;

-- ------------------------------------------------------------
-- 2. SUTKA HISOBI
-- ------------------------------------------------------------

-- [boshi, oxir) oraligʻida nechta sutka BOSHLANGAN.
-- Bir soniya ham oʻtgan boʻlsa — 1 sutka.
CREATE OR REPLACE FUNCTION sutka_soni(p_boshi timestamptz, p_oxir timestamptz)
RETURNS int LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
    WHEN p_boshi IS NULL OR p_oxir IS NULL OR p_oxir <= p_boshi THEN 0
    ELSE ceil(extract(epoch FROM (p_oxir - p_boshi)) / 86400.0)::int
  END
$$;

-- p_boshi dan sanalganda p_kun SANASIGA tushadigan sutka chegarasi.
-- Chegaralar har kuni bir xil soatda (bemor kelgan soatda) boʻladi,
-- shuning uchun har bir sanaga aniq bittasi toʻgʻri keladi.
CREATE OR REPLACE FUNCTION sutka_chegarasi(p_boshi timestamptz, p_kun date)
RETURNS timestamptz LANGUAGE sql IMMUTABLE AS $$
  SELECT p_boshi + GREATEST(0, ceil(extract(epoch FROM (
           (p_kun::timestamp AT TIME ZONE 'Asia/Tashkent') - p_boshi)) / 86400.0))::int
         * interval '24 hours'
$$;

-- Toshkent boʻyicha bugungi sana. current_date Supabase'da UTC boʻyicha —
-- Toshkentda soat 00:00 dan 05:00 gacha u hali kechagi sanani beradi.
CREATE OR REPLACE FUNCTION bugun_tosh() RETURNS date
LANGUAGE sql STABLE AS $$ SELECT (now() AT TIME ZONE 'Asia/Tashkent')::date $$;

COMMENT ON FUNCTION sutka_soni(timestamptz, timestamptz) IS
  'Boshlangan sutkalar soni: ceil(soat / 24). Hisobning asosi.';
COMMENT ON FUNCTION sutka_chegarasi(timestamptz, date) IS
  'Bosqich almashadigan vaqt: tanlangan sanada, bemor kelgan soatida.';

-- ------------------------------------------------------------
-- 3. YANGI YOZUVGA VAQT AVTOMATIK QOʻYILADI
--    bemor_joylashtir() va boshqa yoʻllarga tegmasdan —
--    yotqizishlar ga yoziladigan har qanday yangi qator uchun.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_kirish_vaqti() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.kirish_vaqti IS NULL THEN
    NEW.kirish_vaqti := CASE
      -- shu kuni kiritilyapti: aniq hozirgi soniya
      WHEN NEW.kirish_sana = bugun_tosh() THEN now()
      -- orqa (yoki oldingi) sana: oʻsha kunning 00:00 i — soatini
      -- keyin kirish_vaqti_yoz() bilan aniqlashtirish mumkin
      ELSE NEW.kirish_sana::timestamp AT TIME ZONE 'Asia/Tashkent'
    END;
  END IF;

  IF NEW.davr_boshi_vaqti IS NULL THEN
    NEW.davr_boshi_vaqti := NEW.kirish_vaqti;
  END IF;

  -- sana ustunlari aniq vaqt bilan bir xil boʻlsin
  NEW.davr_boshi := (NEW.davr_boshi_vaqti AT TIME ZONE 'Asia/Tashkent')::date;
  NEW.kirish_vaqt := (NEW.kirish_vaqti AT TIME ZONE 'Asia/Tashkent')::time;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS kirish_vaqti ON yotqizishlar;
CREATE TRIGGER kirish_vaqti
BEFORE INSERT ON yotqizishlar
FOR EACH ROW EXECUTE FUNCTION trg_kirish_vaqti();

-- Bosqich almashganda sana ustuni ham yangilansin
CREATE OR REPLACE FUNCTION trg_davr_sanasi() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.davr_boshi_vaqti IS DISTINCT FROM OLD.davr_boshi_vaqti
     AND NEW.davr_boshi_vaqti IS NOT NULL THEN
    NEW.davr_boshi := (NEW.davr_boshi_vaqti AT TIME ZONE 'Asia/Tashkent')::date;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS davr_sanasi ON yotqizishlar;
CREATE TRIGGER davr_sanasi
BEFORE UPDATE OF davr_boshi_vaqti ON yotqizishlar
FOR EACH ROW EXECUTE FUNCTION trg_davr_sanasi();

-- ------------------------------------------------------------
-- 4. KELGAN VAQTNI ANIQLASHTIRISH
--    Roʻyxatga olish oynasi bemor qabul qilingandan keyin chaqiradi
--    ("Kelgan vaqti" maydoni). Hamrohlari ham shu vaqtga oʻtadi.
--    Faqat BIRINCHI bosqichda — keyin sutkalar surilib ketmasin.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION kirish_vaqti_yoz(p_yotqizish int, p_vaqt timestamptz)
RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE y yotqizishlar%ROWTYPE;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator']::rol_turi[],
                        'kelgan vaqtni yozish');

  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Yotqizish topilmadi.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_vaqt IS NULL THEN
    RAISE EXCEPTION 'Kelgan vaqti koʻrsatilmagan.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_vaqt > now() + interval '5 minutes' THEN
    RAISE EXCEPTION 'Kelgan vaqti kelajakda boʻlishi mumkin emas.' USING ERRCODE = 'check_violation';
  END IF;
  IF y.holat <> 'yotmoqda' THEN
    RAISE EXCEPTION 'Bemor yotmayapti — kelgan vaqtini oʻzgartirib boʻlmaydi.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF COALESCE(y.avvalgi_summa, 0) <> 0 OR y.davr_boshi_vaqti <> y.kirish_vaqti THEN
    RAISE EXCEPTION 'Bemorda bosqich allaqachon almashgan — kelgan vaqtini endi oʻzgartirib boʻlmaydi.'
      USING ERRCODE = 'check_violation';
  END IF;

  UPDATE yotqizishlar
     SET kirish_vaqti     = p_vaqt,
         davr_boshi_vaqti = p_vaqt,
         kirish_sana      = (p_vaqt AT TIME ZONE 'Asia/Tashkent')::date,
         kirish_vaqt      = (p_vaqt AT TIME ZONE 'Asia/Tashkent')::time
   WHERE (id = p_yotqizish OR asosiy_id = p_yotqizish)
     AND holat = 'yotmoqda'
     AND COALESCE(avvalgi_summa, 0) = 0
     AND davr_boshi_vaqti = kirish_vaqti;

  RETURN p_vaqt;
END $$;

-- ------------------------------------------------------------
-- 5. HISOB — sutka boʻyicha
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION hisob(p_yotqizish int) RETURNS numeric
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE
  y record; v_kurs numeric; v_kun int;
BEGIN
  SELECT koyka_id, haqiqiy_chiqish, summa, xona_summa,
         holat_turi, davr_boshi, davr_boshi_vaqti, avvalgi_summa, dam_kunlik_narx
    INTO y FROM yotqizishlar WHERE id = p_yotqizish;
  IF NOT FOUND THEN RETURN 0; END IF;

  -- xonaga joylashtirilmagan bemordan pul olinmaydi
  IF y.koyka_id IS NULL THEN RETURN 0; END IF;

  -- chiqarilgan bemorda summa yakuniy holatda muzlatilgan
  IF y.haqiqiy_chiqish IS NOT NULL THEN
    RETURN COALESCE(y.summa, 0) + COALESCE(y.xona_summa, 0);
  END IF;

  SELECT qiymat INTO v_kurs FROM tariflar WHERE kalit = 'kurs_kun';
  v_kun := sutka_soni(
    COALESCE(y.davr_boshi_vaqti, y.davr_boshi::timestamp AT TIME ZONE 'Asia/Tashkent'),
    now());

  RETURN COALESCE(y.avvalgi_summa, 0)
       + davr_hisob(y.holat_turi, v_kun, y.summa, y.xona_summa, y.dam_kunlik_narx, v_kurs);
END $$;

-- ------------------------------------------------------------
-- 6. CHIQARISHDA MUZLATISH — chiqqan soniyagacha sutka
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_qarz_tekshir() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE
  v_qarz numeric; v_kurs numeric; v_kun int; v_joriy numeric; v_ortiqcha numeric;
BEGIN
  IF NEW.haqiqiy_chiqish IS NOT NULL AND OLD.haqiqiy_chiqish IS NULL THEN

    IF NEW.koyka_id IS NULL THEN
      NEW.summa := 0;
      NEW.xona_summa := 0;
    ELSE
      SELECT qiymat INTO v_kurs FROM tariflar WHERE kalit = 'kurs_kun';
      v_kun := sutka_soni(
        COALESCE(NEW.davr_boshi_vaqti,
                 NEW.davr_boshi::timestamp AT TIME ZONE 'Asia/Tashkent'),
        NEW.haqiqiy_chiqish);

      v_joriy := davr_hisob(NEW.holat_turi, v_kun, NEW.summa, NEW.xona_summa,
                            NEW.dam_kunlik_narx, v_kurs);

      IF NEW.holat_turi = 'dam_olish' THEN
        NEW.xona_summa := 0;
      ELSIF v_kurs IS NOT NULL AND v_kurs > 0 AND v_kun < v_kurs THEN
        NEW.xona_summa := round(COALESCE(NEW.xona_summa, 0) * v_kun::numeric / v_kurs);
      END IF;

      NEW.summa := COALESCE(NEW.avvalgi_summa, 0) + v_joriy - COALESCE(NEW.xona_summa, 0);

      NEW.izoh := COALESCE(NEW.izoh || ' | ', '') ||
        format('Bosqich hisobi: %s sutka (%s), shu bosqich: %s soʻm',
               v_kun, NEW.holat_turi, pul_matn(v_joriy));
    END IF;

    v_qarz := GREATEST(0, NEW.summa + NEW.xona_summa - tolangan(NEW.id));
    IF v_qarz > 0 THEN
      RAISE EXCEPTION 'Bemorni chiqarish mumkin emas. Toʻlanmagan qarzdorlik: % soʻm. Avval buxgalterdan chek olinadi.',
        pul_matn(v_qarz) USING ERRCODE = 'check_violation';
    END IF;

    v_ortiqcha := GREATEST(0, tolangan(NEW.id) - (NEW.summa + NEW.xona_summa));
    IF v_ortiqcha > 0
       AND COALESCE(current_setting('app.ortiqcha_ruxsat', true), '') <> 'ha' THEN
      RAISE EXCEPTION 'Bemorni chiqarish mumkin emas. Bemorga % soʻm qaytarilishi kerak — erta ketgani uchun hisob kamaydi. “Chiqarish va pulni qaytarish” orqali rasmiylashtiring.',
        pul_matn(v_ortiqcha) USING ERRCODE = 'check_violation';
    END IF;

    NEW.holat := 'chiqdi';
  END IF;
  RETURN NEW;
END $$;

-- ------------------------------------------------------------
-- 7. BOSQICH ALMASHTIRADIGAN UCHTA FUNKSIYA
--    Uchalasida ham bir xil qoida: eski bosqich tanlangan
--    kundagi sutka chegarasida yopiladi, yangisi oʻsha
--    chegaradan boshlanadi. Tashqi koʻrinishi (argumentlari,
--    qaytaradigani) oʻzgarmaydi — dastur tegilmaydi.
--    Funksiya matnidagi kun sanash qatorlari almashtiriladi.
-- ------------------------------------------------------------
DO $$
DECLARE
  f text; v_def text; v_yangi text;
BEGIN
  FOREACH f IN ARRAY ARRAY['bemorni_qarovchiga', 'qarovchini_bemorga'] LOOP
    SELECT pg_get_functiondef(p.oid) INTO v_def
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = f;
    IF v_def IS NULL THEN
      RAISE NOTICE '% topilmadi — oʻtkazib yuborildi.', f;
      CONTINUE;
    END IF;
    IF position('sutka_chegarasi' in v_def) > 0 THEN
      RAISE NOTICE '% allaqachon yangilangan.', f;
      CONTINUE;
    END IF;

    v_yangi := v_def;
    -- eski: bugungi kun ham qoʻshib sanalardi
    v_yangi := replace(v_yangi,
      'v_kun := GREATEST(1, current_date - y.davr_boshi + 1);',
      'v_kun := sutka_soni(y.davr_boshi_vaqti, sutka_chegarasi(y.davr_boshi_vaqti, bugun_tosh()));');
    -- eski: yangi bosqich bugundan (bir kun ikki marta ketardi)
    v_yangi := replace(v_yangi,
      'davr_boshi      = current_date,',
      'davr_boshi_vaqti = sutka_chegarasi(y.davr_boshi_vaqti, bugun_tosh()),');

    IF v_yangi = v_def OR position('sutka_chegarasi' in v_yangi) = 0 THEN
      RAISE EXCEPTION '% funksiyasining matni kutilganidek emas — yangilab boʻlmadi.', f;
    END IF;
    EXECUTE v_yangi;
  END LOOP;
END $$;

-- holat_ozgartir (33-fayl): sana — oʻsha kundagi sutka chegarasi
DROP FUNCTION IF EXISTS holat_ozgartir(int, text, date, date, date);

CREATE FUNCTION holat_ozgartir(
  p_yotqizish   int,
  p_yangi_holat text,
  p_sana        date DEFAULT NULL,
  p_tugash      date DEFAULT NULL,
  p_reja        date DEFAULT NULL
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
  v_sana date; v_chegara timestamptz;
  v_yangi_summa numeric := 0; v_yangi_xona numeric := 0;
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
    RAISE EXCEPTION 'Bemor allaqachon chiqarilgan yoki bekor qilingan.' USING ERRCODE = 'check_violation';
  END IF;
  IF y.roli <> 'bemor' THEN
    RAISE EXCEPTION 'Bu amal faqat asosiy bemorga qoʻllanadi (hamroh/qarovchiga emas).'
      USING ERRCODE = 'check_violation';
  END IF;
  IF y.koyka_id IS NULL THEN
    RAISE EXCEPTION 'Xonasiz yozuvda holatni oʻzgartirib boʻlmaydi.' USING ERRCODE = 'check_violation';
  END IF;
  IF y.holat_turi = p_yangi_holat AND p_yangi_holat = 'dam_olish' THEN
    RAISE EXCEPTION 'Bemor allaqachon dam olmoqda.' USING ERRCODE = 'check_violation';
  END IF;

  -- ---- sana → sutka chegarasi ----
  v_sana := COALESCE(p_sana, bugun_tosh());
  IF v_sana > bugun_tosh() THEN
    RAISE EXCEPTION 'Boshlanish sanasi kelajakda boʻlishi mumkin emas.' USING ERRCODE = 'check_violation';
  END IF;
  IF v_sana < y.davr_boshi THEN
    RAISE EXCEPTION 'Boshlanish sanasi joriy bosqich boshlangan kundan (%) oldin boʻlmaydi.',
      to_char(y.davr_boshi, 'DD.MM.YYYY') USING ERRCODE = 'check_violation';
  END IF;

  -- tanlangan kuni, bemor kelgan soatda: shu paytgacha boshlangan
  -- hamma sutka eski bosqichda, keyingisi yangisida
  v_chegara := sutka_chegarasi(y.davr_boshi_vaqti, v_sana);
  v_kun     := sutka_soni(y.davr_boshi_vaqti, v_chegara);

  SELECT qiymat INTO v_kurs FROM tariflar WHERE kalit = 'kurs_kun';
  v_joriy := davr_hisob(y.holat_turi, v_kun, y.summa, y.xona_summa,
                        y.dam_kunlik_narx, v_kurs);

  -- ⭐ qarz turib bosqich almashtirilmaydi
  v_qarz := GREATEST(0, COALESCE(y.avvalgi_summa, 0) + v_joriy - tolangan(p_yotqizish));
  IF v_qarz > 0 THEN
    RAISE EXCEPTION 'Holatni oʻzgartirib boʻlmaydi. Joriy bosqich (%, % sutka) uchun toʻlanmagan qarz bor: % soʻm. Avval toʻlovni qabul qiling.',
      CASE y.holat_turi WHEN 'dam_olish' THEN 'dam olish' ELSE 'davolanish' END,
      v_kun, pul_matn(v_qarz) USING ERRCODE = 'check_violation';
  END IF;

  SELECT x.bolim_id, x.turi, x.id INTO v_bolim, v_turi, v_xona
  FROM koykalar k JOIN xonalar x ON x.id = k.xona_id WHERE k.id = y.koyka_id;

  v_raqam  := y.kurs_raqam;
  v_tugash := NULL;
  v_reja   := y.reja_chiqish;

  IF p_yangi_holat = 'davolanish' THEN
    SELECT bemor_yoshi(b), b.chet_el INTO v_yosh, v_chet FROM bemorlar b WHERE b.id = y.bemor_id;
    v_yangi_summa := narx_hisobla(v_yosh, v_chet, 'bemor'::shaxs_roli, v_bolim, v_turi);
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
    SELECT t.dam_olish_narxi INTO v_yangi_dam_kunlik FROM xona_turlari t WHERE t.nomi = v_turi;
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
    avvalgi_summa    = COALESCE(y.avvalgi_summa, 0) + v_joriy,
    holat_turi       = p_yangi_holat,
    davr_boshi_vaqti = v_chegara,           -- davr_boshi trigger bilan yangilanadi
    summa            = v_yangi_summa,
    xona_summa       = v_yangi_xona,
    dam_kunlik_narx  = v_yangi_dam_kunlik,
    dam_tugash       = v_tugash,
    kurs_raqam       = v_raqam,
    reja_chiqish     = v_reja,
    izoh = COALESCE(izoh || ' | ', '') ||
      format('%s (%s sutka) yakunlandi — %s soʻm. %s %s dan. Kim: %s',
             CASE y.holat_turi WHEN 'dam_olish' THEN 'Dam olish' ELSE 'Davolanish' END,
             v_kun, pul_matn(v_joriy),
             CASE p_yangi_holat WHEN 'dam_olish' THEN 'Dam olish' ELSE v_raqam || '-kurs' END,
             to_char(v_chegara AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI'),
             joriy_fish())
  WHERE id = p_yotqizish;

  RETURN QUERY SELECT v_kun, v_joriy, p_yangi_holat, v_yangi_summa + v_yangi_xona,
                      v_raqam::int, v_tugash, v_reja;
END $$;

COMMENT ON FUNCTION holat_ozgartir(int, text, date, date, date) IS
  'Davolanish ⇄ dam olish. Yangi bosqich tanlangan kuni, bemor kelgan soatda '
  '(sutka chegarasida) boshlanadi — hech bir soat ikki marta hisoblanmaydi.';

-- ------------------------------------------------------------
-- 8. "YOTGAN KUN" KOʻRSATKICHLARI HAM SUTKA BOʻLSIN
--    Chekda "3 kun" deb yozib, 2 sutka pul olish chalkash
--    boʻlardi. Koʻrinish, chek va hisobotdagi ifoda almashadi.
-- ------------------------------------------------------------
DO $$
DECLARE v_def text; v_yangi text; f text;
BEGIN
  -- v_yotqizishlar
  v_def := pg_get_viewdef('v_yotqizishlar'::regclass, true);
  IF position('sutka_soni' in v_def) = 0 THEN
    v_yangi := regexp_replace(v_def,
      'COALESCE\(\(y\.haqiqiy_chiqish AT TIME ZONE ''Asia/Tashkent''::text\)::date, CURRENT_DATE\) - y\.kirish_sana \+ 1 AS yotgan_kun',
      'sutka_soni(y.kirish_vaqti, COALESCE(y.haqiqiy_chiqish, now())) AS yotgan_kun');
    IF v_yangi = v_def THEN
      RAISE NOTICE 'v_yotqizishlar: yotgan_kun ifodasi topilmadi — oʻzgartirilmadi.';
    ELSE
      EXECUTE 'CREATE OR REPLACE VIEW v_yotqizishlar WITH (security_invoker = on) AS ' || v_yangi;
    END IF;
  END IF;

  -- v_koykalar (Xonalar sahifasi) va v_hozir_yotganlar
  FOREACH f IN ARRAY ARRAY['v_koykalar', 'v_hozir_yotganlar'] LOOP
    CONTINUE WHEN to_regclass('public.' || f) IS NULL;
    v_def := pg_get_viewdef(('public.' || f)::regclass, true);
    CONTINUE WHEN position('sutka_soni' in v_def) > 0;
    v_yangi := regexp_replace(v_def,
      'CURRENT_DATE - y\.kirish_sana \+ 1',
      'sutka_soni(y.kirish_vaqti, now())', 'g');
    IF v_yangi = v_def THEN
      RAISE NOTICE '%: yotgan kun ifodasi topilmadi — oʻzgartirilmadi.', f;
    ELSE
      EXECUTE format('CREATE OR REPLACE VIEW %I WITH (security_invoker = on) AS ', f) || v_yangi;
    END IF;
  END LOOP;

  -- chek va hisobot_bemorlar
  FOREACH f IN ARRAY ARRAY['chek', 'hisobot_bemorlar'] LOOP
    SELECT pg_get_functiondef(p.oid) INTO v_def
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = f;
    CONTINUE WHEN v_def IS NULL OR position('sutka_soni' in v_def) > 0;
    v_yangi := regexp_replace(v_def,
      '\(COALESCE\(\(y\.haqiqiy_chiqish AT TIME ZONE ''Asia/Tashkent''\)::date, current_date\)\s*- y\.kirish_sana \+ 1\)',
      'sutka_soni(y.kirish_vaqti, COALESCE(y.haqiqiy_chiqish, now()))');
    IF v_yangi = v_def THEN
      RAISE NOTICE '%: yotgan kun ifodasi topilmadi — oʻzgartirilmadi.', f;
    ELSE
      EXECUTE v_yangi;
    END IF;
  END LOOP;
END $$;

-- ------------------------------------------------------------
-- 9. BELGI
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION sutka_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

-- ------------------------------------------------------------
-- 10. anon hech narsaga tegmasin
-- ------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 11. TEKSHIRUV
--     Eng muhimi — oxirgi ustun: hozir yotgan bemorlarning hisobi
--     fayl ishga tushishidan OLDINGI bilan bir xilmi.
-- ------------------------------------------------------------
SELECT
  CASE WHEN NOT EXISTS (SELECT 1 FROM yotqizishlar
                         WHERE kirish_vaqti IS NULL OR davr_boshi_vaqti IS NULL)
       THEN 'toʻgʻri' ELSE 'XATO' END                          AS "hamma yozuvda vaqt bor",
  CASE WHEN sutka_soni('2026-09-20 19:00+05', '2026-09-22 10:00+05') = 2
       THEN 'toʻgʻri' ELSE 'XATO' END                          AS "19:00 → 10:00 = 2 sutka",
  CASE WHEN (SELECT count(*) FROM _sutka_oldin) = 0
       THEN 'qayta ishga tushirildi — solishtirish shart emas'
       WHEN NOT EXISTS (SELECT 1 FROM _sutka_oldin o
                         WHERE o.hisob IS DISTINCT FROM hisob(o.id))
       THEN format('toʻgʻri — %s ta bemor, hech kimniki oʻzgarmadi',
                   (SELECT count(*) FROM _sutka_oldin))
       ELSE format('XATO — %s ta bemorning hisobi oʻzgardi!',
                   (SELECT count(*) FROM _sutka_oldin o
                     WHERE o.hisob IS DISTINCT FROM hisob(o.id)))
  END                                                          AS "hozirgi bemorlar hisobi";

DROP TABLE IF EXISTS public._sutka_oldin;
