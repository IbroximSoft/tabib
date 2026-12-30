-- ============================================================
-- 42. MIJOZ TALABLARI, 2-QISM   (41_yarim_kun.sql dan KEYIN)
--   · kunni hisobdan ayirish (pul olinmaydi)      · toʻxtagan kursni davom ettirish
--   · ketgan sanani tuzatish (Admin, sabab bilan) · dam olishni kelajakka rejalash
--   · qarovchi ham dam oladi                      · eski bemorni ism boʻyicha taklif
--   · Erkaklar / Ayollar / Oilaviy premium boʻlimlari
-- Mavjud yozuvlarning hisobi oʻzgarmaydi: oxirida tekshiriladi,
-- farq chiqsa hech narsa saqlanmaydi. Qayta ishga tushirish xavfsiz.
-- ============================================================
BEGIN;
SET LOCAL lock_timeout = '10s';

DO $$
BEGIN
  IF to_regprocedure('public.yarim_kun_ornatildi()') IS NULL THEN
    RAISE EXCEPTION 'Avval 41_yarim_kun.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

DROP TABLE IF EXISTS pg_temp.oldingi_42;
CREATE TEMP TABLE oldingi_42 ON COMMIT DROP AS
SELECT y.id, hisob(y.id) AS hisob, tolangan(y.id) AS tolangan,
       to_jsonb(y) - ARRAY['reja_dam','reja_dam_tugash','toxtagan_kurs','chiqish_oldin'] AS yozuv
  FROM yotqizishlar y;

ALTER TABLE yotqizishlar
  ADD COLUMN IF NOT EXISTS reja_dam        date,    -- dam olish shu kundan rejalashtirilgan
  ADD COLUMN IF NOT EXISTS reja_dam_tugash date,
  ADD COLUMN IF NOT EXISTS toxtagan_kurs   jsonb,   -- dam olishga chiqqanda toʻxtagan kurs
  ADD COLUMN IF NOT EXISTS chiqish_oldin   jsonb;   -- chiqishdan oldingi kurs narxi

-- ------------------------------------------------------------
-- 1. HOLAT ALMASHTIRISH: qarovchi ham, toʻxtagan kurs eslab qolinadi
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.holat_ozgartir(p_yotqizish integer, p_yangi_holat text, p_sana date DEFAULT NULL::date, p_tugash date DEFAULT NULL::date, p_reja date DEFAULT NULL::date)
 RETURNS TABLE(yakunlangan_kun integer, yakunlangan_summa numeric, yangi_holat text, yangi_summa numeric, kurs_raqam integer, dam_tugash date, reja_chiqish date)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
  IF y.roli NOT IN ('bemor','qarovchi') THEN
    RAISE EXCEPTION 'Bu amal faqat bemor va qarovchiga qoʻllanadi.'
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
  v_kun := kurs_kun_cheki(y.holat_turi, v_kun, y.kurs_oldin_kun);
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
    v_yangi_summa := narx_hisobla(v_yosh, v_chet, y.roli, v_bolim, v_turi);
    v_yangi_xona  := CASE WHEN y.roli = 'bemor' THEN COALESCE(xona_narxi(v_xona), 0) ELSE 0 END;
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
    kurs_oldin_kun = 0,
    davr_boshi_vaqti = v_chegara,           -- davr_boshi trigger bilan yangilanadi
    summa            = v_yangi_summa,
    xona_summa       = v_yangi_xona,
    dam_kunlik_narx  = v_yangi_dam_kunlik,
    dam_tugash       = v_tugash,
    reja_dam         = NULL,
    reja_dam_tugash  = NULL,
    -- 42: toʻxtagan kurs eslab qolinadi — dam olishdan keyin davom ettirish uchun
    toxtagan_kurs    = CASE WHEN p_yangi_holat = 'dam_olish' THEN jsonb_build_object(
                         'kun', LEAST(COALESCE(v_kurs, 0)::int, y.kurs_oldin_kun + v_kun),
                         'summa', y.summa, 'xona_summa', y.xona_summa,
                         'roli', y.roli, 'bolim', v_bolim, 'turi', v_turi) END,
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
END $function$;

-- Dam olishni toʻxtatib, TOʻXTAGAN KURSNI qolgan kunlari bilan davom ettirish.
-- Yangi kurs narxi yozilmaydi.
CREATE OR REPLACE FUNCTION kursni_davom(
  p_yotqizish int, p_sana date DEFAULT NULL, p_reja date DEFAULT NULL)
RETURNS TABLE (dam_kun int, dam_summa numeric, qolgan_kun int, reja_chiqish date)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  y yotqizishlar%ROWTYPE; t jsonb; v_sana date; v_chegara timestamptz;
  v_kurs int; v_kun int; v_joriy numeric; v_qarz numeric; v_qolgan int; v_reja date;
  v_bolim smallint; v_turi text; v_xona int; v_s numeric; v_x numeric;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator','buxgalter']::rol_turi[],
                        'davolanish/dam olish holatini oʻzgartirish');
  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish FOR UPDATE;
  IF NOT FOUND OR y.holat <> 'yotmoqda' THEN
    RAISE EXCEPTION 'Yotqizish topilmadi yoki bemor chiqib ketgan.' USING ERRCODE = 'check_violation';
  END IF;
  IF y.holat_turi <> 'dam_olish' THEN
    RAISE EXCEPTION 'Bemor hozir dam olmayapti.' USING ERRCODE = 'check_violation';
  END IF;
  t := y.toxtagan_kurs;
  IF t IS NULL OR t->>'roli' <> y.roli::text THEN
    RAISE EXCEPTION 'Toʻxtagan kurs maʼlumoti yoʻq — keyingi kursni boshlang.' USING ERRCODE = 'check_violation';
  END IF;
  SELECT qiymat::int INTO v_kurs FROM tariflar WHERE kalit = 'kurs_kun';
  v_qolgan := v_kurs - (t->>'kun')::int;
  IF v_qolgan <= 0 THEN
    RAISE EXCEPTION 'Oldingi kurs toʻliq tugagan — keyingi kursni boshlang.' USING ERRCODE = 'check_violation';
  END IF;

  v_sana := COALESCE(p_sana, bugun_tosh());
  IF v_sana > bugun_tosh() OR v_sana < y.davr_boshi THEN
    RAISE EXCEPTION 'Sana dam olish boshlangan kun (%) bilan bugun orasida boʻlishi kerak.',
      to_char(y.davr_boshi, 'DD.MM.YYYY') USING ERRCODE = 'check_violation';
  END IF;

  v_chegara := sutka_chegarasi(y.davr_boshi_vaqti, v_sana);
  v_kun     := sutka_soni(y.davr_boshi_vaqti, v_chegara);
  v_joriy   := davr_hisob('dam_olish', v_kun, 0, 0, y.dam_kunlik_narx, v_kurs);
  v_qarz    := GREATEST(0, y.avvalgi_summa + v_joriy - tolangan(y.id));
  IF v_qarz > 0 THEN
    RAISE EXCEPTION 'Davom ettirib boʻlmaydi. Dam olish (% sutka) uchun toʻlanmagan qarz bor: % soʻm. Avval toʻlovni qabul qiling.',
      v_kun, pul_matn(v_qarz) USING ERRCODE = 'check_violation';
  END IF;

  -- xonasi oʻzgarmagan boʻlsa — oʻsha kurs narxi, oʻzgargan boʻlsa — yangi xonaniki
  SELECT x.bolim_id, x.turi, x.id INTO v_bolim, v_turi, v_xona
    FROM koykalar k JOIN xonalar x ON x.id = k.xona_id WHERE k.id = y.koyka_id;
  IF (t->>'bolim')::int = v_bolim AND t->>'turi' = v_turi THEN
    v_s := (t->>'summa')::numeric; v_x := (t->>'xona_summa')::numeric;
  ELSE
    SELECT narx_hisobla(bemor_yoshi(b), b.chet_el, y.roli, v_bolim, v_turi) INTO v_s
      FROM bemorlar b WHERE b.id = y.bemor_id;
    v_x := CASE WHEN y.roli = 'bemor' THEN COALESCE(xona_narxi(v_xona), 0) ELSE 0 END;
  END IF;

  v_reja := COALESCE(p_reja, v_sana + v_qolgan);
  IF v_reja <= v_sana THEN
    RAISE EXCEPTION 'Rejadagi chiqish sanasi davom etgan kundan keyin boʻlishi kerak.' USING ERRCODE = 'check_violation';
  END IF;

  -- oldingi bosqichdagi belgilar yopiladi (bekor qilinsa bu bosqich buzilardi)
  UPDATE dam_kunlari d SET bosqich = d.bosqich || '/yopiq'
   WHERE d.yotqizish_id = y.id AND d.bekor_vaqt IS NULL AND d.bosqich NOT LIKE '%/yopiq';

  UPDATE yotqizishlar u SET
    avvalgi_summa    = y.avvalgi_summa + v_joriy,
    holat_turi       = 'davolanish',
    davr_boshi_vaqti = v_chegara,
    kurs_oldin_kun   = (t->>'kun')::int,
    summa = v_s, xona_summa = v_x,
    dam_kunlik_narx = NULL, dam_tugash = NULL, toxtagan_kurs = NULL,
    reja_chiqish = v_reja,
    izoh = COALESCE(u.izoh || ' | ', '') ||
      format('Dam olish (%s sutka) yakunlandi — %s soʻm. %s-kurs davom etdi (qolgan %s kun) %s dan. Kim: %s',
             v_kun, pul_matn(v_joriy), y.kurs_raqam, v_qolgan,
             to_char(v_chegara AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI'), joriy_fish())
  WHERE u.id = y.id;

  RETURN QUERY SELECT v_kun, v_joriy, v_qolgan, v_reja;
END $$;

-- ------------------------------------------------------------
-- 2. DAM OLISHNI KELAJAKKA REJALASH
--    Kuni kelguncha hisob davolanish boʻyicha boradi. Kuni kelgach ilova
--    rejadagi_damlar() ni chaqiradi va dam olish AYNAN rejadagi kundan yoziladi.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION dam_rejala(
  p_yotqizish int, p_sana date, p_tugash date DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE y yotqizishlar%ROWTYPE;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator','buxgalter']::rol_turi[],
                        'dam olishni rejalashtirish');
  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish FOR UPDATE;
  IF NOT FOUND OR y.holat <> 'yotmoqda' OR y.koyka_id IS NULL
     OR y.roli NOT IN ('bemor','qarovchi') THEN
    RAISE EXCEPTION 'Dam olish faqat xonada yotgan bemor yoki qarovchiga rejalashtiriladi.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_sana IS NOT NULL THEN
    IF y.holat_turi = 'dam_olish' THEN
      RAISE EXCEPTION 'Bemor allaqachon dam olmoqda.' USING ERRCODE = 'check_violation';
    END IF;
    IF p_sana <= bugun_tosh() THEN
      RAISE EXCEPTION 'Reja sanasi ertadan boshlanadi. Bugundan boʻlsa — darhol oʻtkazing.' USING ERRCODE = 'check_violation';
    END IF;
    IF p_tugash < p_sana THEN
      RAISE EXCEPTION 'Dam olish tugash sanasi boshlanish sanasidan oldin boʻlmaydi.' USING ERRCODE = 'check_violation';
    END IF;
  END IF;
  UPDATE yotqizishlar SET reja_dam = p_sana,
         reja_dam_tugash = CASE WHEN p_sana IS NOT NULL THEN p_tugash END,
         izoh = COALESCE(izoh || ' | ', '') || CASE WHEN p_sana IS NULL
           THEN format('Dam olish rejasi bekor qilindi. Kim: %s', joriy_fish())
           ELSE format('Dam olish %s dan rejalashtirildi. Kim: %s',
                       to_char(p_sana, 'DD.MM.YYYY'), joriy_fish()) END
   WHERE id = y.id;
END $$;

CREATE OR REPLACE FUNCTION rejadagi_damlar() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE r record; n int := 0;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator','buxgalter']::rol_turi[],
                        'rejadagi dam olishni boshlash');
  FOR r IN SELECT id, reja_dam, reja_dam_tugash FROM yotqizishlar
            WHERE holat = 'yotmoqda' AND holat_turi = 'davolanish' AND reja_dam <= bugun_tosh()
  LOOP
    BEGIN
      PERFORM holat_ozgartir(r.id, 'dam_olish', r.reja_dam, r.reja_dam_tugash);
      n := n + 1;
    EXCEPTION WHEN check_violation THEN
      NULL;      -- masalan qarzi bor: reja qoladi, kartada ogohlantirish turadi
    END;
  END LOOP;
  RETURN n;
END $$;

-- Rejasi kelgan, lekin oʻtkazilmagan boʻlsa — davolanish narxida chiqib ketmasin
CREATE OR REPLACE FUNCTION trg_reja_dam() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.haqiqiy_chiqish IS NOT NULL AND OLD.haqiqiy_chiqish IS NULL
     AND NEW.holat_turi = 'davolanish'
     AND NEW.reja_dam <= (NEW.haqiqiy_chiqish AT TIME ZONE 'Asia/Tashkent')::date THEN
    RAISE EXCEPTION 'Dam olish % dan rejalashtirilgan, lekin hali oʻtkazilmagan. Avval dam olishga oʻtkazing yoki rejani bekor qiling.',
      to_char(NEW.reja_dam, 'DD.MM.YYYY') USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS a_reja_dam ON yotqizishlar;
CREATE TRIGGER a_reja_dam BEFORE UPDATE OF haqiqiy_chiqish ON yotqizishlar
  FOR EACH ROW EXECUTE FUNCTION trg_reja_dam();

-- ------------------------------------------------------------
-- 3. KUNNI HISOBDAN AYIRISH — dam olish belgisi bilan bir xil yoʻl, narxi 0
-- ------------------------------------------------------------
ALTER TABLE dam_kunlari ADD COLUMN IF NOT EXISTS sabab text;
ALTER TABLE dam_kunlari DROP CONSTRAINT IF EXISTS dam_kunlari_narx_check;
ALTER TABLE dam_kunlari ADD CONSTRAINT dam_kunlari_narx_check CHECK (narx >= 0);

DROP FUNCTION IF EXISTS dam_kun_belgila(int, date);
CREATE OR REPLACE FUNCTION public.dam_kun_belgila(p_yotqizish integer, p_sana date,
  p_bepul boolean DEFAULT false, p_sabab text DEFAULT NULL)
 RETURNS TABLE(narx numeric, yangi_hisob numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  y yotqizishlar%ROWTYPE; v_narx numeric; v_turi text; v_soni int; v_asl timestamptz;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','buxgalter']::rol_turi[],
                        'dam olish kunini belgilash');
  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish FOR UPDATE;
  IF NOT FOUND OR y.holat <> 'yotmoqda' THEN
    RAISE EXCEPTION 'Yotqizish topilmadi yoki bemor chiqib ketgan.' USING ERRCODE = 'check_violation';
  END IF;
  IF COALESCE(p_bepul, false) AND COALESCE(btrim(p_sabab), '') = '' THEN
    RAISE EXCEPTION 'Kun nega hisobdan ayirilayotganini yozing.' USING ERRCODE = 'check_violation';
  END IF;
  IF y.roli NOT IN ('bemor','qarovchi') OR y.koyka_id IS NULL THEN
    RAISE EXCEPTION 'Bu amal faqat xonada yotgan bemor yoki qarovchiga qoʻllanadi.' USING ERRCODE = 'check_violation';
  END IF;
  IF y.holat_turi <> 'davolanish' THEN
    RAISE EXCEPTION 'Bemor hozir dam olmoqda — kunlari allaqachon dam olish narxida.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_sana IS NULL OR p_sana >= bugun_tosh() THEN
    RAISE EXCEPTION 'Faqat oʻtib ketgan kun belgilanadi. Bugundan boshlab dam olsa — “Dam olishga oʻtkazish” tugmasini bosing.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF EXISTS (SELECT 1 FROM dam_kunlari d WHERE d.yotqizish_id = y.id
               AND d.sana = p_sana AND d.bekor_vaqt IS NULL) THEN
    RAISE EXCEPTION '% allaqachon belgilangan (dam olgan yoki hisobdan ayirilgan).', to_char(p_sana, 'DD.MM.YYYY')
      USING ERRCODE = 'check_violation';
  END IF;

  SELECT count(*) INTO v_soni FROM dam_kunlari d
   WHERE d.yotqizish_id = y.id AND d.bekor_vaqt IS NULL AND d.bosqich = dam_bosqich(y);
  v_asl := y.davr_boshi_vaqti - v_soni * interval '24 hours';
  IF p_sana < (v_asl AT TIME ZONE 'Asia/Tashkent')::date THEN
    RAISE EXCEPTION 'Bu kun joriy bosqichdan oldin (bosqich % dan). Yakunlangan bosqich oʻzgartirilmaydi.',
      to_char(v_asl AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY') USING ERRCODE = 'check_violation';
  END IF;
  IF v_soni + 1 > sutka_soni(v_asl, now()) THEN
    RAISE EXCEPTION 'Belgilangan kunlar yotgan sutkalardan koʻp boʻla olmaydi.' USING ERRCODE = 'check_violation';
  END IF;

  IF p_bepul THEN
    v_narx := 0;
  ELSE
    SELECT x.turi, t.dam_olish_narxi INTO v_turi, v_narx
      FROM koykalar k JOIN xonalar x ON x.id = k.xona_id
      LEFT JOIN xona_turlari t ON t.nomi = x.turi WHERE k.id = y.koyka_id;
    IF COALESCE(v_narx, 0) <= 0 THEN
      RAISE EXCEPTION 'Bu xona turi ("%") uchun kunlik dam olish narxi belgilanmagan. Sozlamalardan kiriting.', v_turi
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  INSERT INTO dam_kunlari (yotqizish_id, sana, narx, bosqich, kim, sabab)
  VALUES (y.id, p_sana, v_narx, dam_bosqich(y), joriy_fish(), NULLIF(btrim(p_sabab), ''));

  UPDATE yotqizishlar SET
    avvalgi_summa    = avvalgi_summa + v_narx,
    davr_boshi_vaqti = davr_boshi_vaqti + interval '24 hours',
    izoh = COALESCE(izoh || ' | ', '') ||
CASE WHEN p_bepul
        THEN format('%s — kun hisobdan ayirildi (pul olinmaydi). Sabab: %s. Kim: %s',
                    to_char(p_sana, 'DD.MM.YYYY'), btrim(p_sabab), joriy_fish())
        ELSE format('%s — dam olish kuni deb belgilandi (%s soʻm). Kim: %s',
                    to_char(p_sana, 'DD.MM.YYYY'), pul_matn(v_narx), joriy_fish()) END
  WHERE id = y.id;

  RETURN QUERY SELECT v_narx, hisob(p_yotqizish);
END $function$;

-- ------------------------------------------------------------
-- 4. KETGAN SANANI TUZATISH — faqat Admin, sabab shart, hisob qayta sanaladi
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS chiqish_tuzatish (
  id serial PRIMARY KEY,
  yotqizish_id int NOT NULL REFERENCES yotqizishlar(id) ON DELETE CASCADE,
  eski_vaqt timestamptz NOT NULL, yangi_vaqt timestamptz NOT NULL,
  eski_hisob numeric NOT NULL,    yangi_hisob numeric NOT NULL,
  sabab text NOT NULL, kim text, vaqt timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS chiqish_tuzatish_y ON chiqish_tuzatish (yotqizish_id);
ALTER TABLE chiqish_tuzatish ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS korish ON chiqish_tuzatish;
CREATE POLICY korish ON chiqish_tuzatish FOR SELECT USING ((SELECT joriy_rol()) IS NOT NULL);
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON chiqish_tuzatish FROM authenticated;
GRANT SELECT ON chiqish_tuzatish TO authenticated;

-- chiqarishdan oldin kurs narxi eslab qolinadi (chiqishda summa yakuniy hisobga almashadi)
DO $$
DECLARE d text; eski text := 'IF NEW.haqiqiy_chiqish IS NOT NULL AND OLD.haqiqiy_chiqish IS NULL THEN';
BEGIN
  d := pg_get_functiondef('public.trg_qarz_tekshir()'::regprocedure);
  IF position('chiqish_oldin' in d) > 0 THEN RETURN; END IF;
  IF position(eski in d) = 0 THEN
    RAISE EXCEPTION 'trg_qarz_tekshir() kutilganidek emas — oʻzgartirilmadi.';
  END IF;
  EXECUTE replace(d, eski, eski || '
    NEW.chiqish_oldin := jsonb_build_object(''summa'', OLD.summa, ''xona_summa'', OLD.xona_summa);');
END $$;

-- oxirgi bosqichning puli: p_narx — toʻliq kurs narxi
CREATE OR REPLACE FUNCTION chiqish_bosqich(y yotqizishlar, p_vaqt timestamptz, p_narx numeric,
  OUT kun int, OUT kurs numeric, OUT pul numeric)
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
BEGIN
  SELECT qiymat INTO kurs FROM tariflar WHERE kalit = 'kurs_kun';
  IF y.yarim_kun AND y.holat_turi = 'davolanish' THEN
    kun  := LEAST(muolaja_soni(y.davr_boshi_vaqti, p_vaqt),
                  GREATEST(0, (kurs - y.kurs_oldin_kun) * 2)::int);
    kurs := kurs * 2;
  ELSE
    kun := kurs_kun_cheki(y.holat_turi, sutka_soni(y.davr_boshi_vaqti, p_vaqt), y.kurs_oldin_kun);
  END IF;
  pul := davr_hisob(y.holat_turi, kun, p_narx, 0, y.dam_kunlik_narx, kurs);
END $$;

-- Yangi vaqt bilan hisob qancha boʻladi (hech narsa oʻzgarmaydi).
-- Avval ESKI vaqt bilan sanab koʻramiz: hozirgi hisobga aynan teng chiqmasa
-- (masalan eski qoidada yopilgan yoki qoʻlda tuzatilgan) — rad etiladi.
CREATE OR REPLACE FUNCTION chiqish_hisobi(p_yotqizish int, p_vaqt timestamptz)
RETURNS TABLE (eski_hisob numeric, yangi_hisob numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE y yotqizishlar%ROWTYPE; e record; v_eski numeric; v_joriy numeric; v_narx numeric;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin']::rol_turi[], 'ketgan sanani oʻzgartirish');
  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish;
  IF NOT FOUND OR y.holat <> 'chiqdi' OR y.haqiqiy_chiqish IS NULL OR y.koyka_id IS NULL THEN
    RAISE EXCEPTION 'Faqat xonada yotib, chiqib ketgan bemorning sanasi oʻzgartiriladi.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_vaqt IS NULL OR p_vaqt > now() THEN
    RAISE EXCEPTION 'Ketgan vaqti kelajakda boʻlishi mumkin emas.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_vaqt <= y.davr_boshi_vaqti THEN
    RAISE EXCEPTION 'Ketgan vaqti oxirgi bosqich boshlangan vaqtdan (%) keyin boʻlishi kerak.',
      to_char(y.davr_boshi_vaqti AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI') USING ERRCODE = 'check_violation';
  END IF;

  v_eski  := y.summa + y.xona_summa;
  v_joriy := v_eski - y.avvalgi_summa;
  e := chiqish_bosqich(y, y.haqiqiy_chiqish, 0);
  IF y.chiqish_oldin IS NOT NULL THEN
    v_narx := (y.chiqish_oldin->>'summa')::numeric + (y.chiqish_oldin->>'xona_summa')::numeric;
  ELSIF y.holat_turi = 'dam_olish' THEN
    v_narx := 0;
  ELSIF e.kun >= e.kurs THEN
    v_narx := v_joriy;
  ELSIF e.kun > 0 THEN
    v_narx := round(v_joriy * e.kurs / e.kun, -2);   -- kunlik ulushdan toʻliq narx
  END IF;

  IF v_narx IS NULL OR (chiqish_bosqich(y, y.haqiqiy_chiqish, v_narx)).pul IS DISTINCT FROM v_joriy THEN
    RAISE EXCEPTION 'Bu yozuvning hisobi eski qoidada yopilgan yoki qoʻlda tuzatilgan — avtomatik qayta hisoblab boʻlmaydi.'
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN QUERY SELECT v_eski, y.avvalgi_summa + (chiqish_bosqich(y, p_vaqt, v_narx)).pul;
END $$;

CREATE OR REPLACE FUNCTION chiqish_tuzat(p_yotqizish int, p_vaqt timestamptz, p_sabab text)
RETURNS TABLE (eski_hisob numeric, yangi_hisob numeric, yangi_qarz numeric, qaytariladi numeric)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE y yotqizishlar%ROWTYPE; h record; v_xona numeric; v_ej numeric;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin']::rol_turi[], 'ketgan sanani oʻzgartirish');
  IF COALESCE(btrim(p_sabab), '') = '' THEN
    RAISE EXCEPTION 'Ketgan sana nega oʻzgartirilayotganini yozing.' USING ERRCODE = 'check_violation';
  END IF;
  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish FOR UPDATE;
  SELECT * INTO h FROM chiqish_hisobi(p_yotqizish, p_vaqt);

  -- xona puli hisob ichidagi ulushini saqlaydi
  v_ej   := h.eski_hisob - y.avvalgi_summa;
  v_xona := CASE WHEN v_ej > 0 THEN round(y.xona_summa * (h.yangi_hisob - y.avvalgi_summa) / v_ej) ELSE 0 END;

  INSERT INTO chiqish_tuzatish (yotqizish_id, eski_vaqt, yangi_vaqt, eski_hisob, yangi_hisob, sabab, kim)
  VALUES (y.id, y.haqiqiy_chiqish, p_vaqt, h.eski_hisob, h.yangi_hisob, btrim(p_sabab), joriy_fish());

  UPDATE yotqizishlar SET
    haqiqiy_chiqish = p_vaqt,
    summa = h.yangi_hisob - v_xona, xona_summa = v_xona,
    izoh = COALESCE(izoh || ' | ', '') ||
      format('Ketgan vaqti tuzatildi: %s → %s, hisob %s → %s soʻm. Sabab: %s. Kim: %s',
             to_char(y.haqiqiy_chiqish AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI'),
             to_char(p_vaqt AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI'),
             pul_matn(h.eski_hisob), pul_matn(h.yangi_hisob), btrim(p_sabab), joriy_fish())
  WHERE id = y.id;

  RETURN QUERY SELECT h.eski_hisob, h.yangi_hisob, qarz(y.id), ortiqcha(y.id);
END $$;

-- ------------------------------------------------------------
-- 5. ESKI BEMORNI TAKLIF QILISH — ism yoki telefon boʻyicha, maʼlumotlari bilan
-- ------------------------------------------------------------
DROP FUNCTION IF EXISTS bemor_taklif(text);
CREATE OR REPLACE FUNCTION bemor_taklif(p_matn text)
RETURNS TABLE (id int, fish text, familiya text, ism text, otasining_ismi text, telefon text,
  jins jins_turi, yosh int, tugilgan_sana date, tugilgan_yil int, chet_el boolean, fuqaroligi text,
  viloyat text, tuman text, mahalla text, kocha text, uy_raqami text, kvartira text,
  yotibdi boolean, oxirgi_tashrif date)
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT b.id, b.familiya || ' ' || b.ism, b.familiya, b.ism, b.otasining_ismi, b.telefon,
         b.jins, bemor_yoshi(b), b.tugilgan_sana, b.tugilgan_yil::int, b.chet_el, b.fuqaroligi,
         b.viloyat, b.tuman, b.mahalla, b.kocha, b.uy_raqami, b.kvartira,
         COALESCE(bool_or(y.holat = 'yotmoqda'), false), max(y.kirish_sana)
    FROM bemorlar b LEFT JOIN yotqizishlar y ON y.bemor_id = b.id AND y.holat <> 'bekor'
   WHERE NOT b.hamroh AND length(btrim(p_matn)) >= 3
     AND ((length(regexp_replace(p_matn, '\D', '', 'g')) >= 9
           AND b.telefon_raqam = regexp_replace(p_matn, '\D', '', 'g'))
       OR (p_matn !~ '\d'
           AND (b.familiya || ' ' || b.ism) ILIKE replace(replace(btrim(p_matn), '%', ''), '_', '') || '%'))
   GROUP BY b.id
   ORDER BY max(y.kirish_sana) DESC NULLS LAST
   LIMIT 8
$$;

-- ------------------------------------------------------------
-- 6. PREMIUM BOʻLIMLAR — narxlari "Premium bo'lim"dan koʻchiriladi,
--    keyin Sozlamalarda alohida oʻzgartiriladi. Faqat birinchi safar.
-- ------------------------------------------------------------
DO $$
DECLARE r record; v_premium smallint; v_id smallint; v_eski smallint;
BEGIN
  SELECT id INTO v_premium FROM bolimlar WHERE nomi = 'Premium bo''lim';
  IF v_premium IS NULL THEN RAISE EXCEPTION '"Premium bo''lim" topilmadi.'; END IF;
  FOR r IN SELECT * FROM (VALUES
      ('Erkaklar premium', 'erkak',   'Erkaklar bo''limi'),
      ('Ayollar premium',  'ayol',    'Ayollar bo''limi'),
      ('Oilaviy premium',  'aralash', 'Oilaviy bo''lim')) t(nomi, jins, eski)
  LOOP
    CONTINUE WHEN EXISTS (SELECT 1 FROM bolimlar WHERE nomi = r.nomi);
    SELECT id INTO v_eski FROM bolimlar WHERE nomi = r.eski;
    INSERT INTO bolimlar (nomi, jins, tartib)
      SELECT r.nomi, r.jins::bolim_jinsi, max(tartib) + 1 FROM bolimlar RETURNING id INTO v_id;
    INSERT INTO bolim_narxlari (bolim_id, kalit, qiymat)
      SELECT v_id, kalit, qiymat FROM bolim_narxlari WHERE bolim_id = v_premium;
    UPDATE bronlar SET bolim_id = v_id WHERE holat = 'kutilmoqda' AND bolim_id = v_eski
       AND xona_id IN (SELECT id FROM xonalar WHERE bolim_id = v_eski AND turi = 'Premium');
    UPDATE xonalar SET bolim_id = v_id WHERE bolim_id = v_eski AND turi = 'Premium';
  END LOOP;
END $$;

-- ------------------------------------------------------------
-- 7. KOʻRINISH, HUQUQLAR, TEKSHIRUV
-- ------------------------------------------------------------
DO $$
DECLARE r record; d text; poz int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      ('reja_dam', 'y.reja_dam'), ('reja_dam_tugash', 'y.reja_dam_tugash'),
      ('toxtagan_kun', 'CASE WHEN y.holat_turi = ''dam_olish'' AND y.toxtagan_kurs->>''roli'' = y.roli::text THEN (y.toxtagan_kurs->>''kun'')::int END AS toxtagan_kun')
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

CREATE OR REPLACE FUNCTION talablar_2_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

DO $$
DECLARE v_farq int; v_eski int; v_yangi int;
BEGIN
  SELECT count(*) INTO v_farq
    FROM oldingi_42 o JOIN yotqizishlar y ON y.id = o.id
   WHERE (o.hisob, o.tolangan, o.yozuv) IS DISTINCT FROM (hisob(y.id), tolangan(y.id),
     to_jsonb(y) - ARRAY['reja_dam','reja_dam_tugash','toxtagan_kurs','chiqish_oldin']);
  SELECT count(*) INTO v_eski FROM oldingi_42;
  SELECT count(*) INTO v_yangi FROM yotqizishlar;
  IF v_farq > 0 OR v_eski <> v_yangi THEN
    RAISE EXCEPTION 'TOʻXTATILDI: % ta bemorning hisobi oʻzgardi. Hech narsa saqlanmadi.', v_farq;
  END IF;
END $$;

COMMIT;
NOTIFY pgrst, 'reload schema';
SELECT 'TAYYOR: hammasi oʻzgarishsiz' AS natija;
