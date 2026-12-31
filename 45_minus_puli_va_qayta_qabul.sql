-- ============================================================
-- 45. AYRILGAN KUN PULI, ESKI BEMORNI TAHRIRLAB QABUL QILISH
--     (44_qaytarish_va_sana.sql dan KEYIN; avval shu fayl, keyin sayt)
--   · hisobdan ayirilgan (minus) kun uchun pul mijozga qaytariladi:
--     har bir kun puli bir marta, kunning oʻziga bogʻlab
--   · eski bemor qayta qabul qilinganda formada tuzatilgan ism,
--     telefon, yosh, jins va fuqarolik uning kartasiga ham yoziladi
-- Mavjud yozuvlarning hisobi oʻzgarmaydi: oxirida tekshiriladi,
-- farq chiqsa hech narsa saqlanmaydi. Qayta ishga tushirish xavfsiz.
-- ============================================================
BEGIN;
SET LOCAL lock_timeout = '10s';

DO $$
BEGIN
  IF to_regprocedure('public.qaytarish_va_sana_ornatildi()') IS NULL THEN
    RAISE EXCEPTION 'Avval 44_qaytarish_va_sana.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

DROP TABLE IF EXISTS pg_temp.oldingi_45;
CREATE TEMP TABLE oldingi_45 ON COMMIT DROP AS
SELECT y.id, hisob(y.id) AS hisob, tolangan(y.id) AS tolangan, to_jsonb(y) AS yozuv
  FROM yotqizishlar y;

-- ------------------------------------------------------------
-- 1. AYRILGAN KUN PULI
--    tolov_id — shu kun uchun qaytarilgan pul (manfiy toʻlov).
--    Bogʻlangani uchun bitta kunga ikki marta qaytarilmaydi.
-- ------------------------------------------------------------
ALTER TABLE dam_kunlari ADD COLUMN IF NOT EXISTS tolov_id int
  REFERENCES tolovlar(id) ON DELETE SET NULL;

-- Shu kun uchun hozir qancha qaytariladi: kursning bir kunlik narxi,
-- lekin bemorning ortib turgan pulidan koʻp emas (oldindan toʻlamagan
-- boʻlsa — 0: hisobi kamaygan, qaytariladigan puli yoʻq). Kurs toʻliq
-- yotib boʻlingan boʻlsa hisob kamaymagan — bunda ham 0.
-- Pastga yaxlitlanadi: 1 soʻmlik qarz chiqib, chiqarishni toʻsmasin.
CREATE OR REPLACE FUNCTION minus_kun_puli(p_id int) RETURNS numeric
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE
  d dam_kunlari%ROWTYPE; y yotqizishlar%ROWTYPE;
  v_kurs int; v_chegara int; v_boshi timestamptz; v_oxir timestamptz; v_toliq boolean;
BEGIN
  SELECT * INTO d FROM dam_kunlari WHERE id = p_id;
  IF NOT FOUND OR d.bekor_vaqt IS NOT NULL OR d.narx > 0 OR d.tolov_id IS NOT NULL THEN RETURN 0; END IF;
  SELECT * INTO y FROM yotqizishlar WHERE id = d.yotqizish_id;
  IF y.holat <> 'yotmoqda' OR d.bosqich <> dam_bosqich(y) THEN RETURN 0; END IF;

  SELECT qiymat::int INTO v_kurs FROM tariflar WHERE kalit = 'kurs_kun';
  IF COALESCE(v_kurs, 0) <= 0 THEN RETURN 0; END IF;
  v_chegara := GREATEST(0, v_kurs - COALESCE(y.kurs_oldin_kun, 0));
  v_boshi   := COALESCE(y.davr_boshi_vaqti, y.davr_boshi::timestamp AT TIME ZONE 'Asia/Tashkent');
  v_oxir    := hisob_oxiri(y.id, now());
  v_toliq   := CASE WHEN y.yarim_kun THEN muolaja_soni(v_boshi, v_oxir) >= v_chegara * 2
                    ELSE sutka_soni(v_boshi, v_oxir) >= v_chegara END;
  IF v_toliq THEN RETURN 0; END IF;

  RETURN LEAST(floor((COALESCE(y.summa, 0) + COALESCE(y.xona_summa, 0)) / v_kurs), qaytariladi(y.id));
END $$;

-- Bemor kartasi uchun: ayrilgan kunlar, puli va qaytarilgani
CREATE OR REPLACE FUNCTION minus_kunlar(p_yotqizish int)
RETURNS TABLE (id int, puli numeric, qaytarilgan numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','buxgalter']::rol_turi[], 'ayrilgan kun pulini koʻrish');
  RETURN QUERY
  SELECT d.id, minus_kun_puli(d.id), COALESCE(-t.summa, 0)
    FROM dam_kunlari d LEFT JOIN tolovlar t ON t.id = d.tolov_id
   WHERE d.yotqizish_id = p_yotqizish AND d.bekor_vaqt IS NULL AND d.narx = 0
   ORDER BY d.sana;
END $$;

CREATE OR REPLACE FUNCTION minus_kun_qaytar(
  p_id int, p_usuli tolov_usuli DEFAULT 'naqd', p_summa numeric DEFAULT NULL
) RETURNS TABLE (tolov_id int, qaytarildi numeric, chek_raqam text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE d dam_kunlari%ROWTYPE; v_puli numeric; v_summa numeric; r record;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','buxgalter']::rol_turi[], 'pul qaytarish');

  -- avval yotqizish, keyin belgi: dam_kun_bekor bilan bir xil tartib
  PERFORM 1 FROM yotqizishlar
   WHERE yotqizishlar.id = (SELECT k.yotqizish_id FROM dam_kunlari k WHERE k.id = p_id) FOR UPDATE;
  SELECT * INTO d FROM dam_kunlari k WHERE k.id = p_id FOR UPDATE;
  IF NOT FOUND OR d.bekor_vaqt IS NOT NULL OR d.narx > 0 THEN
    RAISE EXCEPTION 'Hisobdan ayirilgan kun topilmadi yoki bekor qilingan.' USING ERRCODE = 'check_violation';
  END IF;
  IF d.tolov_id IS NOT NULL THEN
    RAISE EXCEPTION '% kunining puli allaqachon qaytarilgan.', to_char(d.sana, 'DD.MM.YYYY')
      USING ERRCODE = 'check_violation';
  END IF;

  v_puli := minus_kun_puli(p_id);
  IF v_puli <= 0 THEN
    RAISE EXCEPTION 'Bu kun uchun qaytariladigan pul yoʻq.' USING ERRCODE = 'check_violation';
  END IF;
  v_summa := round(COALESCE(p_summa, v_puli));
  IF v_summa <= 0 OR v_summa > v_puli THEN
    RAISE EXCEPTION 'Bu kun uchun koʻpi bilan % soʻm qaytariladi. Koʻproq qaytarish uchun "Pulni qaytarish" boʻlimidan foydalaning.',
      pul_matn(v_puli) USING ERRCODE = 'check_violation';
  END IF;

  SELECT * INTO r FROM tolov_qaytar(d.yotqizish_id, v_summa, p_usuli,
    format('%s — hisobdan ayirilgan kun puli', to_char(d.sana, 'DD.MM.YYYY')));
  UPDATE dam_kunlari k SET tolov_id = r.tolov_id WHERE k.id = p_id;

  RETURN QUERY SELECT r.tolov_id, r.qaytarildi, r.chek_raqam;
END $$;

-- ichki: rol tekshiruvi yuqoridagilarda
REVOKE ALL ON FUNCTION minus_kun_puli(int) FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION minus_kun_puli(int) FROM authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION minus_kunlar(int) TO authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION minus_kun_qaytar(int, tolov_usuli, numeric) TO authenticated';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 2. ESKI BEMOR QAYTA KELGANDA TAHRIR SAQLANADI
--    Avval p_bemor_id berilsa ism, telefon, yosh, fuqarolik
--    eskicha qolardi. Qolgan qismi oʻzgarmagan.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION bemor_joylashtir(
  p_familiya text, p_ism text, p_jins jins_turi, p_telefon text, p_yosh int, p_chet_el boolean,
  p_roli shaxs_roli, p_koyka int, p_kirish date, p_reja_chiqish date,
  p_oldindan numeric DEFAULT 0, p_asosiy int DEFAULT NULL, p_bemor_id int DEFAULT NULL
) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_bemor int; v_yotqizish int; v_summa numeric; v_xona_summa numeric := 0;
  v_xona int; v_bolim smallint; v_xona_turi text; v_mavjud int; v_raqam text;
  b bemorlar%ROWTYPE; n bemorlar%ROWTYPE;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator']::rol_turi[],
                        'bemorni ro''yxatga olish');
  v_raqam := regexp_replace(COALESCE(p_telefon,''), '\D', '', 'g');

  IF p_bemor_id IS NOT NULL THEN
    SELECT * INTO b FROM bemorlar WHERE id = p_bemor_id FOR UPDATE;
    v_bemor := b.id;
    IF v_bemor IS NULL THEN
      RAISE EXCEPTION 'Bemor topilmadi (id: %).', p_bemor_id;
    END IF;
    IF NOT b.hamroh AND v_raqam <> '' AND EXISTS (
         SELECT 1 FROM bemorlar x WHERE NOT x.hamroh AND x.telefon_raqam = v_raqam AND x.id <> b.id) THEN
      RAISE EXCEPTION 'Bu telefon raqami boshqa bemorga yozilgan.' USING ERRCODE = 'unique_violation';
    END IF;
    -- boʻsh kelgan maydon eskisini oʻchirmaydi
    UPDATE bemorlar u SET
      familiya   = COALESCE(NULLIF(btrim(p_familiya), ''), b.familiya),
      ism        = COALESCE(NULLIF(btrim(p_ism), ''), b.ism),
      jins       = COALESCE(p_jins, b.jins),
      telefon    = CASE WHEN v_raqam <> '' THEN btrim(p_telefon) ELSE b.telefon END,
      yosh       = COALESCE(p_yosh, b.yosh),
      chet_el    = COALESCE(p_chet_el, b.chet_el),
      fuqaroligi = CASE WHEN COALESCE(p_chet_el, b.chet_el) = b.chet_el THEN b.fuqaroligi
                        WHEN p_chet_el THEN 'Chet el fuqarosi' ELSE 'O''zbekiston' END
    WHERE u.id = b.id
    RETURNING * INTO n;
  ELSE
    IF p_roli = 'bemor' AND v_raqam <> '' THEN
      SELECT x.id INTO v_mavjud FROM bemorlar x
       WHERE NOT x.hamroh AND x.telefon_raqam = v_raqam LIMIT 1;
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

  -- ism yoki telefon tuzatilgan boʻlsa — izi qoladi
  IF p_bemor_id IS NOT NULL AND (b.familiya, b.ism, b.telefon_raqam)
       IS DISTINCT FROM (n.familiya, n.ism, n.telefon_raqam) THEN
    UPDATE yotqizishlar SET izoh = COALESCE(izoh || ' | ', '') ||
      format('Qayta qabulda tuzatildi: %s %s, %s → %s %s, %s. Kim: %s',
             b.familiya, b.ism, b.telefon, n.familiya, n.ism, n.telefon, joriy_fish())
    WHERE id = v_yotqizish;
  END IF;

  IF p_oldindan > 0 THEN
    PERFORM huquq_tekshir(
      ARRAY['super_admin','buxgalter','administrator']::rol_turi[],
      'oldindan to''lovni kiritish');
    INSERT INTO tolovlar (yotqizish_id, summa, sana, izoh, kim)
    VALUES (v_yotqizish, p_oldindan, p_kirish, 'Oldindan to''lov', joriy_fish());
  END IF;

  RETURN v_yotqizish;
END $$;

CREATE OR REPLACE FUNCTION minus_puli_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

-- ------------------------------------------------------------
-- HIMOYA: birorta yozuv yoki hisob oʻzgarsa — hammasi bekor
-- ------------------------------------------------------------
DO $$
DECLARE v_farq int; v_eski int; v_yangi int;
BEGIN
  SELECT count(*) INTO v_farq FROM oldingi_45 o JOIN yotqizishlar y ON y.id = o.id
   WHERE (o.hisob, o.tolangan, o.yozuv) IS DISTINCT FROM (hisob(y.id), tolangan(y.id), to_jsonb(y));
  SELECT count(*) INTO v_eski FROM oldingi_45;
  SELECT count(*) INTO v_yangi FROM yotqizishlar;
  IF v_farq > 0 OR v_eski <> v_yangi THEN
    RAISE EXCEPTION 'TOʻXTATILDI: % ta bemorning hisobi oʻzgardi. Hech narsa saqlanmadi.', v_farq;
  END IF;
END $$;

COMMIT;
NOTIFY pgrst, 'reload schema';
SELECT 'TAYYOR: hammasi oʻzgarishsiz' AS natija;
