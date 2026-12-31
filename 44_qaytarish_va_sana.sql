-- ============================================================
-- 44. QAYTARISH ALOHIDA, BUGUNGI KUN, KETGAN SANA
--     (43_dam_chet_el.sql dan KEYIN; avval shu fayl, keyin sayt)
--   · pul qaytarish bemorni chiqarmaydi; summa qoʻlda yoziladi,
--     hisoblangan summa — tavsiya
--   · chiqarish pul qaytarmaydi: ortiqcha pul "qaytarilishi kerak"
--     boʻlib yozuvda qoladi va alohida qaytariladi
--   · bugungi kunni ham dam olish / hisobdan ayirish mumkin
--   · ketgan sana oldingi bosqichlarga ham (dam olish, xona almashish,
--     qarovchi) oʻtadi — buning uchun bosqichlar tarixi yozib boriladi
-- Mavjud yozuvlarning hisobi oʻzgarmaydi: oxirida tekshiriladi,
-- farq chiqsa hech narsa saqlanmaydi. Qayta ishga tushirish xavfsiz.
-- ============================================================
BEGIN;
SET LOCAL lock_timeout = '10s';

DO $$
BEGIN
  IF to_regprocedure('public.dam_narxi(text,boolean)') IS NULL THEN
    RAISE EXCEPTION 'Avval 43_dam_chet_el.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

DROP TABLE IF EXISTS pg_temp.oldingi_44;
CREATE TEMP TABLE oldingi_44 ON COMMIT DROP AS
SELECT y.id, hisob(y.id) AS hisob, tolangan(y.id) AS tolangan, to_jsonb(y) AS yozuv
  FROM yotqizishlar y;

-- ------------------------------------------------------------
-- 1. PULNI QAYTARISH — yotgan bemorga ham, chiqarmasdan
--    Chegara: toʻlangan puldan koʻp qaytarilmaydi. Hisoblangan
--    summadan koʻp boʻlsa — izoh shart (farqi bemorga qarz boʻladi).
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION tolov_qaytar(
  p_yotqizish int, p_summa numeric,
  p_usuli tolov_usuli DEFAULT 'naqd', p_izoh text DEFAULT NULL
) RETURNS TABLE (tolov_id int, qaytarildi numeric, qolgan_ortiqcha numeric, chek_raqam text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  y yotqizishlar%ROWTYPE; v_id int; v_tolangan numeric; v_tavsiya numeric;
  v_izoh text := NULLIF(btrim(p_izoh), '');
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','buxgalter']::rol_turi[], 'pul qaytarish');

  -- qator qulflanadi: ikki kassir bir vaqtda ikki marta qaytarib yubormasin
  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Yotqizish topilmadi.' USING ERRCODE = 'check_violation';
  END IF;
  IF y.holat = 'bekor' AND y.haqiqiy_chiqish IS NULL THEN
    RAISE EXCEPTION 'Yozuv bekor qilingan — undan pul qaytarib boʻlmaydi.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_summa IS NULL OR round(p_summa) <= 0 THEN
    RAISE EXCEPTION 'Qaytariladigan summa noldan katta boʻlishi kerak.' USING ERRCODE = 'check_violation';
  END IF;
  p_summa := round(p_summa);

  v_tolangan := tolangan(p_yotqizish);
  v_tavsiya  := qaytariladi(p_yotqizish);
  IF p_summa > v_tolangan THEN
    RAISE EXCEPTION 'Bemor jami % soʻm toʻlagan — undan koʻp qaytarib boʻlmaydi.', pul_matn(v_tolangan)
      USING ERRCODE = 'check_violation';
  END IF;
  IF p_summa > v_tavsiya AND v_izoh IS NULL THEN
    RAISE EXCEPTION 'Hisob boʻyicha % soʻm qaytariladi, siz % soʻm yozdingiz. Sababini izohga yozing.',
      pul_matn(v_tavsiya), pul_matn(p_summa) USING ERRCODE = 'check_violation';
  END IF;

  INSERT INTO tolovlar (yotqizish_id, summa, usuli, kim, izoh)
  VALUES (p_yotqizish, -p_summa, p_usuli, joriy_fish(),
          'QAYTARILDI: ' || COALESCE(v_izoh, 'ortiqcha toʻlov') ||
          CASE WHEN p_summa > v_tavsiya
               THEN format(' (hisob boʻyicha %s soʻm edi)', pul_matn(v_tavsiya)) ELSE '' END)
  RETURNING id INTO v_id;

  RETURN QUERY SELECT v_id, p_summa, qaytariladi(p_yotqizish), 'CHK-' || lpad(v_id::text, 6, '0');
END $$;

-- ------------------------------------------------------------
-- 2. CHIQARISH — pul qaytarmaydi. Qarz tekshiruvi oʻz joyida.
--    Ortiqcha pul yoʻqolmaydi: ortiqcha() uni koʻrsatib turadi.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION bemor_chiqar(p_yotqizish int, p_vaqt timestamptz DEFAULT now())
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_bor boolean;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','buxgalter']::rol_turi[], 'bemorni chiqarish');

  PERFORM set_config('app.ortiqcha_ruxsat', 'ha', true);
  UPDATE yotqizishlar SET haqiqiy_chiqish = p_vaqt
   WHERE id = p_yotqizish AND holat = 'yotmoqda';
  v_bor := FOUND;
  PERFORM set_config('app.ortiqcha_ruxsat', '', true);

  IF NOT v_bor THEN
    RAISE EXCEPTION 'Yotqizish topilmadi yoki bemor allaqachon chiqarilgan.'
      USING ERRCODE = 'check_violation';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 3. BUGUNGI KUNNI BELGILASH
--    Belgi bosqich boshini 24 soat suradi. Oʻtgan kun toʻliq sanalgani
--    uchun bu toʻgʻri; bugun esa hali tugamagan. Shuning uchun belgilangan
--    kunning oʻzida hisob shu kun toʻliq oʻtgandek sanaladi — surish uni
--    aynan qoplaydi va oldingi kunlar hisobdan tushib qolmaydi.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION belgili_kun_oxiri(p_yarim boolean, p_boshi timestamptz, p_kun date)
RETURNS timestamptz LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT CASE WHEN p_yarim
    THEN ((p_kun + 1)::timestamp AT TIME ZONE 'Asia/Tashkent') - interval '1 second'
    ELSE sutka_chegarasi(p_boshi - interval '24 hours', p_kun) + interval '24 hours' END
$$;

CREATE OR REPLACE FUNCTION hisob_oxiri(p_yotqizish int, p_oxir timestamptz)
RETURNS timestamptz LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT COALESCE((
    SELECT belgili_kun_oxiri(y.yarim_kun, y.davr_boshi_vaqti, d.sana)
      FROM dam_kunlari d JOIN yotqizishlar y ON y.id = d.yotqizish_id
     WHERE d.yotqizish_id = p_yotqizish AND d.bekor_vaqt IS NULL
       AND d.sana = (p_oxir AT TIME ZONE 'Asia/Tashkent')::date
       AND y.holat_turi = 'davolanish' AND d.bosqich = dam_bosqich(y)), p_oxir)
$$;

DO $$
DECLARE d text;
BEGIN
  d := pg_get_functiondef('public.hisob(int)'::regprocedure);
  IF position('hisob_oxiri(' in d) = 0 THEN
    IF position('now()' in d) = 0 OR position('y record; v_kurs' in d) = 0
       OR position('  SELECT qiymat INTO v_kurs' in d) = 0 THEN
      RAISE EXCEPTION 'hisob() kutilganidek emas — oʻzgartirilmadi.';
    END IF;
    d := replace(d, 'now()', 'v_oxir');
    d := replace(d, 'y record; v_kurs', 'y record; v_oxir timestamptz; v_kurs');
    d := replace(d, '  SELECT qiymat INTO v_kurs',
      '  v_oxir := hisob_oxiri(p_yotqizish, now());   -- 44: bugun belgilangan boʻlsa
  SELECT qiymat INTO v_kurs');
    EXECUTE d;
  END IF;

  d := pg_get_functiondef('public.trg_qarz_tekshir()'::regprocedure);
  IF position('hisob_oxiri(' in d) = 0 THEN
    IF (length(d) - length(replace(d, 'NEW.haqiqiy_chiqish)', ''))) / length('NEW.haqiqiy_chiqish)') <> 2 THEN
      RAISE EXCEPTION 'trg_qarz_tekshir() kutilganidek emas — oʻzgartirilmadi.';
    END IF;
    EXECUTE replace(d, 'NEW.haqiqiy_chiqish)', 'hisob_oxiri(NEW.id, NEW.haqiqiy_chiqish))');
  END IF;

  d := pg_get_functiondef('public.dam_kun_belgila(int,date,boolean,text)'::regprocedure);
  IF position('p_sana > bugun_tosh()' in d) = 0 THEN
    IF position('p_sana >= bugun_tosh()' in d) = 0
       OR position('Faqat oʻtib ketgan kun belgilanadi. Bugundan boshlab dam olsa — “Dam olishga oʻtkazish” tugmasini bosing.' in d) = 0
       OR position('v_soni + 1 > sutka_soni(v_asl, now())' in d) = 0 THEN
      RAISE EXCEPTION 'dam_kun_belgila() kutilganidek emas — oʻzgartirilmadi.';
    END IF;
    d := replace(d, 'p_sana >= bugun_tosh()', 'p_sana > bugun_tosh()');
    d := replace(d, 'Faqat oʻtib ketgan kun belgilanadi. Bugundan boshlab dam olsa — “Dam olishga oʻtkazish” tugmasini bosing.',
                    'Faqat bugun yoki oʻtib ketgan kun belgilanadi.');
    -- bugungi sutka hali boshlanmagan boʻlishi mumkin — kalendar kuni bilan
    d := replace(d, 'v_soni + 1 > sutka_soni(v_asl, now())',
      'v_soni + 1 > GREATEST(sutka_soni(v_asl, now()), bugun_tosh() - (v_asl AT TIME ZONE ''Asia/Tashkent'')::date + 1)');
    EXECUTE d;
  END IF;
END $$;

-- Belgilangan kun yangi bosqichga tushib qolsa, u ikki marta sanaladi
CREATE OR REPLACE FUNCTION trg_belgi_tekshir() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
DECLARE v_sana date;
BEGIN
  IF dam_bosqich(NEW) IS DISTINCT FROM dam_bosqich(OLD) THEN
    SELECT max(d.sana) INTO v_sana FROM dam_kunlari d
     WHERE d.yotqizish_id = OLD.id AND d.bekor_vaqt IS NULL AND d.bosqich = dam_bosqich(OLD)
       AND d.sana >= (NEW.davr_boshi_vaqti AT TIME ZONE 'Asia/Tashkent')::date;
    IF v_sana IS NOT NULL THEN
      RAISE EXCEPTION '% kuni dam olish yoki hisobdan ayirilgan deb belgilangan. Avval shu belgini bekor qiling, keyin bu amalni bajaring.',
        to_char(v_sana, 'DD.MM.YYYY') USING ERRCODE = 'check_violation';
    END IF;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS belgi_tekshir ON yotqizishlar;
CREATE TRIGGER belgi_tekshir BEFORE UPDATE OF davr_boshi_vaqti ON yotqizishlar
  FOR EACH ROW EXECUTE FUNCTION trg_belgi_tekshir();

-- ------------------------------------------------------------
-- 4. BOSQICHLAR TARIXI — yopilgan har bir bosqichning narxi va boshi.
--    Shu fayldan oldin yopilgan bosqichlar bu yerda YOʻQ (taxmin qilinmaydi).
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS yotqizish_bosqich (
  id serial PRIMARY KEY,
  yotqizish_id    int NOT NULL REFERENCES yotqizishlar(id) ON DELETE CASCADE,
  boshi           timestamptz NOT NULL,   -- belgilarsiz, haqiqiy boshlanishi
  holat_turi      text NOT NULL,
  yarim_kun       boolean NOT NULL,
  narx            numeric NOT NULL,       -- toʻliq kurs narxi
  dam_kunlik_narx numeric,
  kurs_oldin_kun  int NOT NULL,
  avvalgi         numeric NOT NULL,       -- shu bosqichgacha yigʻilgan hisob
  belgilar        jsonb NOT NULL,         -- [{sana, narx}]
  vaqt            timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS yotqizish_bosqich_y ON yotqizish_bosqich (yotqizish_id, boshi);
ALTER TABLE yotqizish_bosqich ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS korish ON yotqizish_bosqich;
CREATE POLICY korish ON yotqizish_bosqich FOR SELECT USING ((SELECT joriy_rol()) IS NOT NULL);
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON yotqizish_bosqich FROM authenticated;
GRANT SELECT ON yotqizish_bosqich TO authenticated;

CREATE OR REPLACE FUNCTION bosqich_belgilari(y yotqizishlar,
  OUT royxat jsonb, OUT soni int, OUT puli numeric)
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT COALESCE(jsonb_agg(jsonb_build_object('sana', d.sana, 'narx', d.narx)), '[]'::jsonb),
         count(*)::int, COALESCE(sum(d.narx), 0)
    FROM dam_kunlari d
   WHERE d.yotqizish_id = y.id AND d.bekor_vaqt IS NULL AND d.bosqich = dam_bosqich(y)
$$;

CREATE OR REPLACE FUNCTION trg_bosqich_tarixi() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE b record;
BEGIN
  IF OLD.koyka_id IS NOT NULL AND OLD.davr_boshi_vaqti IS NOT NULL
     AND OLD.haqiqiy_chiqish IS NULL AND NEW.haqiqiy_chiqish IS NULL
     AND (dam_bosqich(NEW), NEW.summa, NEW.xona_summa, NEW.dam_kunlik_narx)
         IS DISTINCT FROM (dam_bosqich(OLD), OLD.summa, OLD.xona_summa, OLD.dam_kunlik_narx) THEN
    b := bosqich_belgilari(OLD);
    INSERT INTO yotqizish_bosqich (yotqizish_id, boshi, holat_turi, yarim_kun, narx,
      dam_kunlik_narx, kurs_oldin_kun, avvalgi, belgilar)
    VALUES (OLD.id, OLD.davr_boshi_vaqti - b.soni * interval '24 hours', OLD.holat_turi,
      OLD.yarim_kun, OLD.summa + OLD.xona_summa, OLD.dam_kunlik_narx, OLD.kurs_oldin_kun,
      OLD.avvalgi_summa - b.puli, b.royxat);
  END IF;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS bosqich_tarixi ON yotqizishlar;
CREATE TRIGGER bosqich_tarixi AFTER UPDATE ON yotqizishlar
  FOR EACH ROW EXECUTE FUNCTION trg_bosqich_tarixi();

-- ------------------------------------------------------------
-- 5. KETGAN SANANI ISTALGAN KUNGA OʻZGARTIRISH
-- ------------------------------------------------------------
-- Bitta bosqichning p_vaqt gacha boʻlgan puli. Faqat p_vaqt gacha
-- boʻlgan belgilar hisobga olinadi.
CREATE OR REPLACE FUNCTION bosqich_puli(
  p_holat text, p_yarim boolean, p_boshi timestamptz, p_belgilar jsonb,
  p_narx numeric, p_dam numeric, p_oldin int, p_vaqt timestamptz,
  OUT kun int, OUT kurs numeric, OUT pul numeric, OUT belgi_puli numeric)
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE
  v_kun date := (p_vaqt AT TIME ZONE 'Asia/Tashkent')::date;
  v_soni int; v_shu_kun boolean; v_boshi timestamptz; v_oxir timestamptz := p_vaqt;
BEGIN
  SELECT count(*)::int, COALESCE(sum(t.narx), 0), COALESCE(bool_or(t.sana = v_kun), false)
    INTO v_soni, belgi_puli, v_shu_kun
    FROM jsonb_to_recordset(p_belgilar) AS t(sana date, narx numeric) WHERE t.sana <= v_kun;
  v_boshi := p_boshi + v_soni * interval '24 hours';
  IF v_shu_kun THEN v_oxir := belgili_kun_oxiri(p_yarim, v_boshi, v_kun); END IF;

  SELECT qiymat INTO kurs FROM tariflar WHERE kalit = 'kurs_kun';
  IF p_yarim AND p_holat = 'davolanish' AND kurs > 0 THEN
    kun  := LEAST(muolaja_soni(v_boshi, v_oxir), GREATEST(0, (kurs - p_oldin) * 2)::int);
    kurs := kurs * 2;
  ELSE
    kun := kurs_kun_cheki(p_holat, sutka_soni(v_boshi, v_oxir), p_oldin);
  END IF;
  pul := davr_hisob(p_holat, kun, p_narx, 0, p_dam, kurs);
END $$;

-- p_vaqt da ketgan boʻlsa hisob qancha. hisob = NULL — avtomatik sanab
-- boʻlmaydi: oʻsha kunlarning narxi saqlanmagan yoki hisob qoʻlda tuzatilgan.
-- Hozirgi sana bilan sanab koʻriladi: hozirgi hisobga teng chiqishi shart.
CREATE OR REPLACE FUNCTION chiqish_sanoq(p_yotqizish int, p_vaqt timestamptz,
  OUT hisob numeric, OUT narx numeric)
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE
  y yotqizishlar%ROWTYPE; b record; e record; r yotqizish_bosqich%ROWTYPE;
  v_boshi timestamptz; v_avvalgi numeric; v_joriy numeric; v_eski numeric; v_vaqt timestamptz;
BEGIN
  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish;
  b := bosqich_belgilari(y);
  v_boshi   := y.davr_boshi_vaqti - b.soni * interval '24 hours';
  v_avvalgi := y.avvalgi_summa - b.puli;
  v_eski    := y.summa + y.xona_summa;

  -- oxirgi bosqichning toʻliq narxi
  IF y.chiqish_oldin IS NOT NULL THEN
    narx := (y.chiqish_oldin->>'summa')::numeric + (y.chiqish_oldin->>'xona_summa')::numeric;
  ELSIF y.holat_turi = 'dam_olish' THEN
    narx := 0;
  ELSE
    e := bosqich_puli(y.holat_turi, y.yarim_kun, v_boshi, b.royxat, 0, NULL, y.kurs_oldin_kun, y.haqiqiy_chiqish);
    v_joriy := v_eski - v_avvalgi - e.belgi_puli;
    narx := CASE WHEN e.kun >= e.kurs THEN v_joriy
                 WHEN e.kun > 0 THEN round(v_joriy * e.kurs / e.kun, -2) END;
  END IF;
  IF narx IS NULL THEN RETURN; END IF;

  FOREACH v_vaqt IN ARRAY ARRAY[y.haqiqiy_chiqish, p_vaqt] LOOP
    IF v_vaqt > v_boshi THEN
      e := bosqich_puli(y.holat_turi, y.yarim_kun, v_boshi, b.royxat, narx,
                        y.dam_kunlik_narx, y.kurs_oldin_kun, v_vaqt);
      hisob := v_avvalgi + e.belgi_puli + e.pul;
    ELSE
      SELECT * INTO r FROM yotqizish_bosqich t
       WHERE t.yotqizish_id = y.id AND t.boshi < v_vaqt ORDER BY t.boshi DESC, t.id DESC LIMIT 1;
      IF NOT FOUND THEN hisob := NULL; RETURN; END IF;
      e := bosqich_puli(r.holat_turi, r.yarim_kun, r.boshi, r.belgilar, r.narx,
                        r.dam_kunlik_narx, r.kurs_oldin_kun, v_vaqt);
      hisob := r.avvalgi + e.belgi_puli + e.pul;
    END IF;
    IF v_vaqt = y.haqiqiy_chiqish AND hisob IS DISTINCT FROM v_eski THEN
      hisob := NULL; RETURN;
    END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION chiqish_tekshir(p_yotqizish int, p_vaqt timestamptz) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE y yotqizishlar%ROWTYPE; v_keyingi timestamptz;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin']::rol_turi[], 'ketgan sanani oʻzgartirish');
  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish;
  IF NOT FOUND OR y.holat <> 'chiqdi' OR y.haqiqiy_chiqish IS NULL OR y.koyka_id IS NULL THEN
    RAISE EXCEPTION 'Faqat xonada yotib, chiqib ketgan bemorning sanasi oʻzgartiriladi.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_vaqt IS NULL OR p_vaqt > now() THEN
    RAISE EXCEPTION 'Ketgan vaqti kelajakda boʻlishi mumkin emas.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_vaqt <= y.kirish_vaqti THEN
    RAISE EXCEPTION 'Ketgan vaqti kelgan vaqtidan (%) keyin boʻlishi kerak.',
      to_char(y.kirish_vaqti AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI') USING ERRCODE = 'check_violation';
  END IF;
  SELECT min(k.kirish_vaqti) INTO v_keyingi FROM yotqizishlar k
   WHERE k.bemor_id = y.bemor_id AND k.holat <> 'bekor' AND k.kirish_vaqti > y.kirish_vaqti;
  IF p_vaqt > v_keyingi THEN
    RAISE EXCEPTION 'Bu bemor % da qayta yotqizilgan — ketgan vaqti undan keyin boʻlolmaydi.',
      to_char(v_keyingi AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI') USING ERRCODE = 'check_violation';
  END IF;
END $$;

-- HINT = 'qolda' — ilova shunda hisobni qoʻlda kiritish maydonini ochadi
CREATE OR REPLACE FUNCTION chiqish_hisobi(p_yotqizish int, p_vaqt timestamptz)
RETURNS TABLE (eski_hisob numeric, yangi_hisob numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE h numeric;
BEGIN
  PERFORM chiqish_tekshir(p_yotqizish, p_vaqt);
  h := (chiqish_sanoq(p_yotqizish, p_vaqt)).hisob;
  IF h IS NULL THEN
    RAISE EXCEPTION 'Bu sana uchun hisobni avtomatik chiqarib boʻlmaydi: oʻsha kunlarning narxi saqlanmagan yoki hisob qoʻlda tuzatilgan. Yangi hisobni qoʻlda kiriting.'
      USING ERRCODE = 'check_violation', HINT = 'qolda';
  END IF;
  RETURN QUERY SELECT y.summa + y.xona_summa, h FROM yotqizishlar y WHERE y.id = p_yotqizish;
END $$;

DROP FUNCTION IF EXISTS chiqish_tuzat(int, timestamptz, text);
CREATE OR REPLACE FUNCTION chiqish_tuzat(
  p_yotqizish int, p_vaqt timestamptz, p_sabab text, p_hisob numeric DEFAULT NULL)
RETURNS TABLE (eski_hisob numeric, yangi_hisob numeric, yangi_qarz numeric, qaytariladi numeric)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE y yotqizishlar%ROWTYPE; s record; v_eski numeric; v_yangi numeric; v_xona numeric;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin']::rol_turi[], 'ketgan sanani oʻzgartirish');
  IF COALESCE(btrim(p_sabab), '') = '' THEN
    RAISE EXCEPTION 'Ketgan sana nega oʻzgartirilayotganini yozing.' USING ERRCODE = 'check_violation';
  END IF;
  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish FOR UPDATE;
  PERFORM chiqish_tekshir(p_yotqizish, p_vaqt);
  s := chiqish_sanoq(p_yotqizish, p_vaqt);
  v_eski := y.summa + y.xona_summa;

  IF s.hisob IS NOT NULL AND p_hisob IS NOT NULL THEN
    RAISE EXCEPTION 'Bu sana uchun hisob avtomatik chiqadi — qoʻlda kiritilmaydi.' USING ERRCODE = 'check_violation';
  ELSIF s.hisob IS NULL AND p_hisob IS NULL THEN
    RAISE EXCEPTION 'Bu sana uchun hisobni avtomatik chiqarib boʻlmaydi. Yangi hisobni qoʻlda kiriting.'
      USING ERRCODE = 'check_violation', HINT = 'qolda';
  ELSIF p_hisob < 0 THEN
    RAISE EXCEPTION 'Hisob manfiy boʻlmaydi.' USING ERRCODE = 'check_violation';
  END IF;
  v_yangi := COALESCE(s.hisob, round(p_hisob));
  -- xona puli hisob ichidagi ulushini saqlaydi
  v_xona  := CASE WHEN v_eski > 0 THEN round(y.xona_summa * v_yangi / v_eski) ELSE 0 END;

  INSERT INTO chiqish_tuzatish (yotqizish_id, eski_vaqt, yangi_vaqt, eski_hisob, yangi_hisob, sabab, kim)
  VALUES (y.id, y.haqiqiy_chiqish, p_vaqt, v_eski, v_yangi,
          btrim(p_sabab) || CASE WHEN p_hisob IS NOT NULL THEN ' (hisob qoʻlda kiritildi)' ELSE '' END,
          joriy_fish());

  UPDATE yotqizishlar u SET
    haqiqiy_chiqish = p_vaqt,
    summa = v_yangi - v_xona, xona_summa = v_xona,
    -- oxirgi bosqich narxi eslab qolinadi — sanani yana oʻzgartirish mumkin boʻlsin
    chiqish_oldin = CASE WHEN y.chiqish_oldin IS NULL AND s.hisob IS NOT NULL
      THEN jsonb_build_object('summa', s.narx, 'xona_summa', 0) ELSE y.chiqish_oldin END,
    izoh = COALESCE(u.izoh || ' | ', '') ||
      format('Ketgan vaqti tuzatildi: %s → %s, hisob %s → %s soʻm%s. Sabab: %s. Kim: %s',
             to_char(y.haqiqiy_chiqish AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI'),
             to_char(p_vaqt AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI'),
             pul_matn(v_eski), pul_matn(v_yangi),
             CASE WHEN p_hisob IS NOT NULL THEN ' (qoʻlda)' ELSE '' END,
             btrim(p_sabab), joriy_fish())
  WHERE u.id = y.id;

  RETURN QUERY SELECT v_eski, v_yangi, qarz(y.id), ortiqcha(y.id);
END $$;

-- ichki funksiyalar: rol tekshiruvi yuqoridagilarda, tashqaridan chaqirilmaydi
REVOKE ALL ON FUNCTION chiqish_sanoq(int, timestamptz) FROM PUBLIC, authenticated;
REVOKE ALL ON FUNCTION chiqish_tekshir(int, timestamptz) FROM PUBLIC, authenticated;

CREATE OR REPLACE FUNCTION qaytarish_va_sana_ornatildi() RETURNS boolean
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
  SELECT count(*) INTO v_farq FROM oldingi_44 o JOIN yotqizishlar y ON y.id = o.id
   WHERE (o.hisob, o.tolangan, o.yozuv) IS DISTINCT FROM (hisob(y.id), tolangan(y.id), to_jsonb(y));
  SELECT count(*) INTO v_eski FROM oldingi_44;
  SELECT count(*) INTO v_yangi FROM yotqizishlar;
  IF v_farq > 0 OR v_eski <> v_yangi THEN
    RAISE EXCEPTION 'TOʻXTATILDI: % ta bemorning hisobi oʻzgardi. Hech narsa saqlanmadi.', v_farq;
  END IF;
END $$;

COMMIT;
NOTIFY pgrst, 'reload schema';
SELECT 'TAYYOR: hammasi oʻzgarishsiz' AS natija;
