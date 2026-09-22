-- ============================================================
--  37_xona_imtiyoz_yosh.sql
--  01 … 36 dan KEYIN ishga tushiriladi. Idempotent.
--
--  1. XONA ALMASHGANDA NARX
--     Avvalgi koyka_biriktir():
--       · bemorda xona pulini BUTUN BOSQICH uchun orqaga qarab
--         almashtirardi — Standartda yotgan 5 kun ham Premium
--         narxida hisoblanib qolardi (teskarisida — arzonlashardi);
--       · qarovchining narxiga umuman tegmasdi, garchi u 32-fayldan
--         beri xona turiga bogʻliq boʻlsa ham;
--       · dam olayotgan bemorda kunlik dam narxi eski xonaniki
--         boʻlib qolardi.
--     Endi xona almashganda (narxi farq qilsa):
--       · eski xonada yotilgan sutkalar ESKI narxda muzlaydi va
--         hisobga qoʻshiladi — qarz boʻlsa ham TOʻXTATILMAYDI,
--         qarz yangi xonaga oʻtib ketaveradi (mijoz talabi);
--       · shu kungi sutka chegarasidan (bemor kelgan soatda)
--         YANGI xona narxi ishlaydi — dam olish/yangi kurs bilan
--         bir xil qoida;
--       · kurs YANGIDAN BOSHLANMAYDI: 10 kunlik kursning 4 kuni
--         Standartda oʻtgan boʻlsa, Premiumda qolgan 6 kun
--         hisoblanadi (kurs_oldin_kun ustuni).
--
--  2. IMTIYOZLI SOAT (mijoz qarori)
--     Toʻliq sutkadan keyin N soat ichida chiqsa, oʻsha sutka
--     hisoblanmaydi. Boshida N = 3, Sozlamalardan oʻzgaradi
--     (tariflar.imtiyoz_soat).
--       1-kuni 08:00 kelib, 7-kuni 10:00 ketdi = 6 sutka + 2 soat
--         → 6 sutka (avval 7)
--       20.09 19:00 → 22.09 10:00 = 1 sutka + 15 soat → 2 sutka
--     Birinchi sutka doim hisoblanadi.
--
--  3. YOSH — FAQAT YILGA QARAB
--     Mijoz: "tugʻilgan yil yozilsa yoshi toʻlib qolsin, oy-kunga
--     qaramasin". Endi yosh = joriy yil − tugʻilgan yil.
--     DIQQAT: narx yoshga bogʻliq (5/10/15 yosh chegaralari).
--     Hozir yotganlarning summasi qabulda yozilgan — oʻzgarmaydi.
--     Faqat bundan keyingi qabul va yangi kurslarda yangi yosh
--     ishlaydi.
--
--  HOZIR YOTGAN BEMORLAR
--     Xona almashishi va kurs_oldin_kun ularga taʼsir qilmaydi
--     (hammasida 0). Imtiyozli soat ularga ham ishlaydi — lekin
--     36-faylda ularning kelgan vaqti 00:00 deb yozilgan, shuning
--     uchun farq faqat tungi 00:00–03:00 da seziladi (bemor
--     foydasiga). Haqiqiy kelgan soatini bemor kartasidan
--     tuzatish mumkin.
-- ============================================================

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'sutka_ornatildi') THEN
    RAISE EXCEPTION 'Avval 36_sutka_hisobi.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 0. YANGI USTUN VA TARIF
-- ------------------------------------------------------------
ALTER TABLE yotqizishlar ADD COLUMN IF NOT EXISTS kurs_oldin_kun smallint NOT NULL DEFAULT 0;
COMMENT ON COLUMN yotqizishlar.kurs_oldin_kun IS
  'Joriy kursning oldingi xona(lar)da oʻtgan sutkalari. Xona almashganda '
  'kurs yangidan boshlanmasin — faqat qolgan kunlar hisoblansin.';

INSERT INTO tariflar (kalit, qiymat, izoh)
VALUES ('imtiyoz_soat', 3,
        'Toʻliq sutkadan keyin shuncha soat ichida chiqsa, oʻsha sutka hisoblanmaydi.')
ON CONFLICT (kalit) DO NOTHING;

-- ------------------------------------------------------------
-- 1. SUTKA — imtiyozli soat bilan
--    Bosqich chegaralarida (aniq 24 soatlik karra) natija
--    oʻzgarmaydi — imtiyoz faqat oxirgi toʻlmagan sutkaga tegadi.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION sutka_soni(p_boshi timestamptz, p_oxir timestamptz)
RETURNS int LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE s numeric; tola int; qoldiq numeric; imt numeric;
BEGIN
  IF p_boshi IS NULL OR p_oxir IS NULL OR p_oxir <= p_boshi THEN RETURN 0; END IF;
  s    := extract(epoch FROM (p_oxir - p_boshi));
  tola := floor(s / 86400.0)::int;
  IF tola = 0 THEN RETURN 1; END IF;           -- birinchi sutka doim hisoblanadi
  qoldiq := s - tola * 86400.0;
  SELECT COALESCE(qiymat, 0) * 3600 INTO imt FROM tariflar WHERE kalit = 'imtiyoz_soat';
  RETURN tola + CASE WHEN qoldiq > COALESCE(imt, 0) THEN 1 ELSE 0 END;
END $$;

COMMENT ON FUNCTION sutka_soni(timestamptz, timestamptz) IS
  'Sutkalar soni: toʻliq 24 soatlar + oxirgi boshlangan sutka (agar u '
  'imtiyozli soatdan oshgan boʻlsa). Birinchi sutka doim hisoblanadi.';

-- ------------------------------------------------------------
-- 2. KURS CHEGARASI — xona almashgan kursda faqat qolgan kunlar
--    kurs_oldin_kun = 0 boʻlsa hech narsa oʻzgarmaydi.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION kurs_kun_cheki(p_holat_turi text, p_kun int, p_oldin int)
RETURNS int LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT CASE
    WHEN p_holat_turi = 'davolanish' AND COALESCE(p_oldin, 0) > 0 THEN
      LEAST(p_kun, GREATEST(0,
        COALESCE((SELECT qiymat FROM tariflar WHERE kalit = 'kurs_kun'), 0)::int - p_oldin))
    ELSE p_kun
  END
$$;

-- ------------------------------------------------------------
-- 3. HISOB
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION hisob(p_yotqizish int) RETURNS numeric
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE
  y record; v_kurs numeric; v_kun int;
BEGIN
  SELECT koyka_id, haqiqiy_chiqish, summa, xona_summa, holat_turi, davr_boshi,
         davr_boshi_vaqti, avvalgi_summa, dam_kunlik_narx, kurs_oldin_kun
    INTO y FROM yotqizishlar WHERE id = p_yotqizish;
  IF NOT FOUND THEN RETURN 0; END IF;
  IF y.koyka_id IS NULL THEN RETURN 0; END IF;
  IF y.haqiqiy_chiqish IS NOT NULL THEN
    RETURN COALESCE(y.summa, 0) + COALESCE(y.xona_summa, 0);
  END IF;

  SELECT qiymat INTO v_kurs FROM tariflar WHERE kalit = 'kurs_kun';
  v_kun := sutka_soni(
    COALESCE(y.davr_boshi_vaqti, y.davr_boshi::timestamp AT TIME ZONE 'Asia/Tashkent'),
    now());
  v_kun := kurs_kun_cheki(y.holat_turi, v_kun, y.kurs_oldin_kun);

  RETURN COALESCE(y.avvalgi_summa, 0)
       + davr_hisob(y.holat_turi, v_kun, y.summa, y.xona_summa, y.dam_kunlik_narx, v_kurs);
END $$;

-- ------------------------------------------------------------
-- 4. CHIQARISHDA MUZLATISH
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
      v_kun := kurs_kun_cheki(NEW.holat_turi, v_kun, NEW.kurs_oldin_kun);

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
-- 5. BOSQICH ALMASHTIRADIGAN FUNKSIYALAR — kurs chegarasi
--    va yangi kursda kurs_oldin_kun = 0.
--    holat_ozgartir va ikkala qarovchi funksiyasi 36-faylda
--    yozilgan matnga qoʻshimcha qator qoʻshiladi.
-- ------------------------------------------------------------
DO $$
DECLARE f text; v_def text; v_yangi text;
BEGIN
  FOREACH f IN ARRAY ARRAY['holat_ozgartir', 'bemorni_qarovchiga', 'qarovchini_bemorga'] LOOP
    SELECT pg_get_functiondef(p.oid) INTO v_def
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = f;
    IF v_def IS NULL THEN
      RAISE EXCEPTION '% topilmadi.', f;
    END IF;
    CONTINUE WHEN position('kurs_kun_cheki' in v_def) > 0;

    v_yangi := v_def;
    -- muzlatishda kurs chegarasi
    v_yangi := replace(v_yangi,
      'v_joriy := davr_hisob(y.holat_turi, v_kun,',
      'v_kun := kurs_kun_cheki(y.holat_turi, v_kun, y.kurs_oldin_kun);
  v_joriy := davr_hisob(y.holat_turi, v_kun,');
    -- yangi bosqich — yangi kurs yoki dam olish: oldingi kunlar nol
    v_yangi := regexp_replace(v_yangi,
      '(davr_boshi_vaqti\s*=\s*)',
      'kurs_oldin_kun = 0,
    \1');

    IF position('kurs_kun_cheki' in v_yangi) = 0
       OR position('kurs_oldin_kun = 0' in v_yangi) = 0 THEN
      RAISE EXCEPTION '% funksiyasining matni kutilganidek emas — yangilab boʻlmadi.', f;
    END IF;
    EXECUTE v_yangi;
  END LOOP;
END $$;

-- ------------------------------------------------------------
-- 6. XONA ALMASHTIRISH
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION koyka_biriktir(p_yotqizish int, p_koyka int)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  y yotqizishlar%ROWTYPE;
  v_yosh int; v_chet boolean;
  v_eski_turi text; v_eski_bolim smallint;
  v_yangi_turi text; v_yangi_bolim smallint; v_yangi_xona int;
  v_s numeric; v_x numeric; v_d numeric;
  v_kurs numeric; v_chegara timestamptz; v_kun int; v_joriy numeric;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator']::rol_turi[],
                        'xonaga joylashtirish');

  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish FOR UPDATE;
  IF NOT FOUND OR y.holat IS DISTINCT FROM 'yotmoqda' THEN
    RAISE EXCEPTION 'Yotqizish topilmadi yoki bemor chiqib ketgan.'
      USING ERRCODE = 'check_violation';
  END IF;

  -- ---- A. BIRINCHI MARTA JOYLASHTIRISH (xonasiz edi) — avvalgidek ----
  IF y.koyka_id IS NULL OR p_koyka IS NULL THEN
    UPDATE yotqizishlar SET koyka_id = p_koyka WHERE id = p_yotqizish;
    IF p_koyka IS NOT NULL AND y.roli = 'bemor' THEN
      SELECT k.xona_id INTO v_yangi_xona FROM koykalar k WHERE k.id = p_koyka;
      UPDATE yotqizishlar SET xona_summa = xona_narxi(v_yangi_xona) WHERE id = p_yotqizish;
    END IF;
    RETURN;
  END IF;

  IF p_koyka = y.koyka_id THEN RETURN; END IF;

  -- ---- B. XONADAN XONAGA OʻTISH ----
  SELECT x.turi, x.bolim_id INTO v_eski_turi, v_eski_bolim
    FROM koykalar k JOIN xonalar x ON x.id = k.xona_id WHERE k.id = y.koyka_id;
  SELECT x.turi, x.bolim_id, x.id INTO v_yangi_turi, v_yangi_bolim, v_yangi_xona
    FROM koykalar k JOIN xonalar x ON x.id = k.xona_id WHERE k.id = p_koyka;
  IF v_yangi_xona IS NULL THEN
    RAISE EXCEPTION 'Koyka topilmadi.' USING ERRCODE = 'check_violation';
  END IF;

  -- xona turi ham, boʻlimi ham bir xil — narx oʻzgarmaydi, shunchaki koʻchadi
  IF v_eski_turi IS NOT DISTINCT FROM v_yangi_turi
     AND v_eski_bolim IS NOT DISTINCT FROM v_yangi_bolim THEN
    UPDATE yotqizishlar SET koyka_id = p_koyka WHERE id = p_yotqizish;
    RETURN;
  END IF;

  -- yangi xonadagi narx (shu rol va shu bosqich uchun)
  SELECT bemor_yoshi(b), b.chet_el INTO v_yosh, v_chet FROM bemorlar b WHERE b.id = y.bemor_id;
  IF y.holat_turi = 'dam_olish' THEN
    v_s := 0; v_x := 0;
    SELECT t.dam_olish_narxi INTO v_d FROM xona_turlari t WHERE t.nomi = v_yangi_turi;
    IF COALESCE(v_d, 0) <= 0 THEN
      RAISE EXCEPTION 'Yangi xona turi ("%") uchun kunlik dam olish narxi belgilanmagan. Sozlamalardan kiriting.',
        v_yangi_turi USING ERRCODE = 'check_violation';
    END IF;
  ELSE
    v_d := NULL;
    v_s := narx_hisobla(v_yosh, v_chet, y.roli, v_yangi_bolim, v_yangi_turi);
    v_x := CASE WHEN y.roli = 'bemor' THEN COALESCE(xona_narxi(v_yangi_xona), 0) ELSE 0 END;
  END IF;

  -- narxi oʻzgarmasa — shunchaki koʻchiramiz
  IF v_s IS NOT DISTINCT FROM y.summa
     AND v_x IS NOT DISTINCT FROM y.xona_summa
     AND v_d IS NOT DISTINCT FROM y.dam_kunlik_narx THEN
    UPDATE yotqizishlar SET koyka_id = p_koyka WHERE id = p_yotqizish;
    RETURN;
  END IF;

  -- narx oʻzgaradi: eski xonadagi sutkalar eski narxda muzlaydi.
  -- Chegara — bugungi sutka chegarasi (bemor kelgan soatda), xuddi
  -- dam olish / yangi kurs kabi. Qarz tekshirilmaydi — qarz bilan
  -- ham koʻchiriladi, u hisobda qolaveradi.
  SELECT qiymat INTO v_kurs FROM tariflar WHERE kalit = 'kurs_kun';
  v_chegara := sutka_chegarasi(y.davr_boshi_vaqti, bugun_tosh());
  v_kun     := sutka_soni(y.davr_boshi_vaqti, v_chegara);
  v_kun     := kurs_kun_cheki(y.holat_turi, v_kun, y.kurs_oldin_kun);
  v_joriy   := davr_hisob(y.holat_turi, v_kun, y.summa, y.xona_summa,
                          y.dam_kunlik_narx, v_kurs);

  UPDATE yotqizishlar SET
    koyka_id         = p_koyka,
    avvalgi_summa    = COALESCE(y.avvalgi_summa, 0) + v_joriy,
    davr_boshi_vaqti = v_chegara,
    -- kurs yangidan boshlanmaydi: oldingi xonadagi kunlar eslab qolinadi
    kurs_oldin_kun   = CASE WHEN y.holat_turi = 'davolanish'
                            THEN LEAST(COALESCE(v_kurs, 0)::int, y.kurs_oldin_kun + v_kun)
                            ELSE 0 END,
    summa            = v_s,
    xona_summa       = v_x,
    dam_kunlik_narx  = v_d,
    izoh = COALESCE(izoh || ' | ', '') ||
      format('Xona almashdi: %s → %s. Eski xonada %s sutka — %s soʻm. Yangi narx %s dan. Kim: %s',
             COALESCE(v_eski_turi, '?'), COALESCE(v_yangi_turi, '?'),
             v_kun, pul_matn(v_joriy),
             to_char(v_chegara AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI'),
             joriy_fish())
  WHERE id = p_yotqizish;
END $$;

COMMENT ON FUNCTION koyka_biriktir(int, int) IS
  'Joylashtirish va xona almashtirish. Narx farq qilsa eski xonadagi sutkalar '
  'eski narxda muzlaydi, yangi narx bugungi sutka chegarasidan ishlaydi; kurs '
  'davom etadi (kurs_oldin_kun). Qarz boʻlsa ham koʻchiriladi.';

-- ------------------------------------------------------------
-- 7. YOSH — FAQAT YILGA QARAB
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION bemor_yoshi(b bemorlar) RETURNS int
LANGUAGE sql STABLE AS $$
  SELECT COALESCE(
    CASE WHEN b.tugilgan_sana IS NOT NULL
         THEN (date_part('year', (now() AT TIME ZONE 'Asia/Tashkent'))
             - date_part('year', b.tugilgan_sana))::int END,
    b.yosh)
$$;

COMMENT ON FUNCTION bemor_yoshi(bemorlar) IS
  'Yosh = joriy yil − tugʻilgan yil (oy-kunga qaralmaydi — mijoz talabi).';

-- ------------------------------------------------------------
-- 8. BELGI
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION xona_imtiyoz_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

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
  CASE WHEN EXISTS (SELECT 1 FROM tariflar WHERE kalit = 'imtiyoz_soat')
       THEN 'toʻgʻri' ELSE 'XATO' END                            AS "imtiyoz tarifi",
  CASE WHEN sutka_soni('2026-09-15 08:00+05', '2026-09-21 10:00+05') = 6
       THEN 'toʻgʻri' ELSE 'XATO' END                            AS "6 kun + 2 soat = 6",
  CASE WHEN sutka_soni('2026-09-20 19:00+05', '2026-09-22 10:00+05') = 2
       THEN 'toʻgʻri' ELSE 'XATO' END                            AS "39 soat = 2",
  CASE WHEN sutka_soni('2026-09-20 19:00+05', '2026-09-20 21:00+05') = 1
       THEN 'toʻgʻri' ELSE 'XATO' END                            AS "birinchi sutka = 1",
  CASE WHEN (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              WHERE n.nspname = 'public'
                AND p.proname IN ('holat_ozgartir','bemorni_qarovchiga','qarovchini_bemorga')
                AND pg_get_functiondef(p.oid) LIKE '%kurs_kun_cheki%') = 3
       THEN 'toʻgʻri' ELSE 'XATO' END                            AS "3 funksiya yangilandi";
