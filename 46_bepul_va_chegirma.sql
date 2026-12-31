-- ============================================================
-- 46. BEPUL DAVOLASH VA CHEGIRMA
--     (45_minus_puli_va_qayta_qabul.sql dan KEYIN; avval shu fayl,
--      keyin sayt. 44 yoki 45 qayta ishlatilsa — 46 ham qayta)
--   · chegirma turi: bepul (hammasi), foiz (1–99 %), summa (soʻmda)
--   · faqat Admin belgilaydi va bekor qiladi, sababi shart,
--     faqat yotgan bemorga; kim, qachon, nega — jadvalda qoladi
--   · chegirma BUTUN tashrif hisobidan ayriladi (davolanish, dam
--     olish, xona). Toʻliq hisob ham saqlanib turadi:
--       hisob_toliq() — chegirmasiz,  hisob() — toʻlanadigan
--     Qarz, chiqarish, qaytarish, roʻyxat va hisobotlar hisob() dan
--     oladi — hammasi oʻzi toʻgʻrilanadi
-- Chegirmasi yoʻq bemorlarning hisobi oʻzgarmaydi: oxirida
-- tekshiriladi, farq chiqsa hech narsa saqlanmaydi.
-- Qayta ishga tushirish xavfsiz.
-- ============================================================
BEGIN;
SET LOCAL lock_timeout = '10s';

DO $$
BEGIN
  IF to_regprocedure('public.minus_puli_ornatildi()') IS NULL THEN
    RAISE EXCEPTION 'Avval 45_minus_puli_va_qayta_qabul.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

DROP TABLE IF EXISTS pg_temp.oldingi_46;
CREATE TEMP TABLE oldingi_46 ON COMMIT DROP AS
SELECT y.id, hisob(y.id) AS hisob, tolangan(y.id) AS tolangan, qarz(y.id) AS qarz,
       qaytariladi(y.id) AS qaytariladi, ortiqcha(y.id) AS ortiqcha, to_jsonb(y) AS yozuv
  FROM yotqizishlar y;

-- ------------------------------------------------------------
-- 1. JADVAL — har bemorda bitta faol chegirma, eskilari tarixda
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS chegirmalar (
  id           serial PRIMARY KEY,
  yotqizish_id int NOT NULL REFERENCES yotqizishlar(id) ON DELETE CASCADE,
  turi         text NOT NULL CHECK (turi IN ('bepul', 'foiz', 'summa')),
  qiymat       numeric(12,2),
  sabab        text NOT NULL CHECK (btrim(sabab) <> ''),
  kim          text,
  yaratilgan   timestamptz NOT NULL DEFAULT now(),
  -- hisobning chegirma tegmaydigan qismi (xizmat hisobiga oʻtkazilgan
  -- ortiqcha toʻlov — ortiqcha_hisobga)
  chegirmasiz  numeric(12,0) NOT NULL DEFAULT 0,
  bekor_vaqt   timestamptz,
  bekor_kim    text,
  bekor_sabab  text,
  CONSTRAINT chegirmalar_qiymat CHECK (CASE turi
    WHEN 'bepul' THEN qiymat IS NULL
    WHEN 'foiz'  THEN qiymat IS NOT NULL AND qiymat > 0 AND qiymat < 100
    ELSE qiymat IS NOT NULL AND qiymat > 0 END)
);
CREATE UNIQUE INDEX IF NOT EXISTS chegirmalar_faol ON chegirmalar (yotqizish_id) WHERE bekor_vaqt IS NULL;
CREATE INDEX IF NOT EXISTS chegirmalar_yotqizish ON chegirmalar (yotqizish_id);

ALTER TABLE chegirmalar ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS korish ON chegirmalar;
CREATE POLICY korish ON chegirmalar FOR SELECT USING ((SELECT joriy_rol()) IS NOT NULL);
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    EXECUTE 'REVOKE ALL ON chegirmalar FROM authenticated';     -- yozish faqat funksiyalar orqali
    EXECUTE 'GRANT SELECT ON chegirmalar TO authenticated';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 2. HISOB
-- ------------------------------------------------------------
-- toʻliq hisobdan toʻlanadigan summa
CREATE OR REPLACE FUNCTION chegirmali(p_yotqizish int, p_toliq numeric) RETURNS numeric
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT COALESCE((
    SELECT GREATEST(0, p_toliq - CASE c.turi
             WHEN 'bepul' THEN GREATEST(0, p_toliq - c.chegirmasiz)
             WHEN 'foiz'  THEN round(GREATEST(0, p_toliq - c.chegirmasiz) * c.qiymat / 100)
             ELSE LEAST(round(c.qiymat), GREATEST(0, p_toliq - c.chegirmasiz)) END)
      FROM chegirmalar c WHERE c.yotqizish_id = p_yotqizish AND c.bekor_vaqt IS NULL), p_toliq)
$$;

-- bir kunlik narxning toʻlanadigan ulushi (ayrilgan kun puli uchun).
-- Summadagi chegirma kunga bogʻliq emas — kun toʻliq narxda kamayadi.
CREATE OR REPLACE FUNCTION chegirma_ulushi(p_yotqizish int) RETURNS numeric
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT COALESCE((
    SELECT CASE c.turi WHEN 'bepul' THEN 0 WHEN 'foiz' THEN 1 - c.qiymat / 100 ELSE 1 END
      FROM chegirmalar c WHERE c.yotqizish_id = p_yotqizish AND c.bekor_vaqt IS NULL), 1)
$$;

-- Hozirgi hisob() aynan oʻzi hisob_toliq() nomini oladi
DO $$
DECLARE v text;
BEGIN
  SELECT pg_get_functiondef('public.hisob(int)'::regprocedure) INTO v;
  IF position('chegirmali(' in v) = 0 THEN
    EXECUTE replace(v, 'FUNCTION public.hisob(', 'FUNCTION public.hisob_toliq(');
  END IF;
END $$;
CREATE OR REPLACE FUNCTION hisob(p_yotqizish int) RETURNS numeric
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
BEGIN
  RETURN chegirmali(p_yotqizish, hisob_toliq(p_yotqizish));
END $$;

-- ------------------------------------------------------------
-- 3. QARZNI OʻZI SANAYDIGAN FUNKSIYALAR
--    Faqat koʻrsatilgan ifoda almashadi, qolgan matni oʻsha-oʻsha.
--    Kutilgan ifoda topilmasa — toʻxtaydi, hech narsa saqlanmaydi.
-- ------------------------------------------------------------
DO $$
DECLARE r record; v text; n int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    -- chiqarish: toʻliq hisob muzlaydi, qarz chegirma bilan tekshiriladi
    ('trg_qarz_tekshir()', 'NEW.summa + NEW.xona_summa - tolangan(NEW.id)',
                           'chegirmali(NEW.id, NEW.summa + NEW.xona_summa) - tolangan(NEW.id)'),
    ('trg_qarz_tekshir()', 'tolangan(NEW.id) - (NEW.summa + NEW.xona_summa)',
                           'tolangan(NEW.id) - chegirmali(NEW.id, NEW.summa + NEW.xona_summa)'),
    -- bosqich almashishi
    ('bemorni_qarovchiga(int)', 'COALESCE(y.avvalgi_summa, 0) + v_joriy - tolangan(p_yotqizish)',
                                'chegirmali(p_yotqizish, COALESCE(y.avvalgi_summa, 0) + v_joriy) - tolangan(p_yotqizish)'),
    ('qarovchini_bemorga(int,date)', 'COALESCE(y.avvalgi_summa, 0) + v_joriy - tolangan(p_yotqizish)',
                                'chegirmali(p_yotqizish, COALESCE(y.avvalgi_summa, 0) + v_joriy) - tolangan(p_yotqizish)'),
    ('holat_ozgartir(int,text,date,date,date)', 'COALESCE(y.avvalgi_summa, 0) + v_joriy - tolangan(p_yotqizish)',
                                'chegirmali(p_yotqizish, COALESCE(y.avvalgi_summa, 0) + v_joriy) - tolangan(p_yotqizish)'),
    ('kursni_davom(int,date,date)', 'y.avvalgi_summa + v_joriy - tolangan(y.id)',
                                'chegirmali(y.id, y.avvalgi_summa + v_joriy) - tolangan(y.id)'),
    -- ketgan sana: ekranga toʻlanadigan summa chiqadi
    ('chiqish_hisobi(int,timestamptz)', 'SELECT y.summa + y.xona_summa, h FROM',
                                'SELECT chegirmali(y.id, y.summa + y.xona_summa), chegirmali(y.id, h) FROM'),
    ('chiqish_tuzat(int,timestamptz,text,numeric)', 'RETURN QUERY SELECT v_eski, v_yangi, qarz(y.id)',
                                'RETURN QUERY SELECT chegirmali(y.id, v_eski), chegirmali(y.id, v_yangi), qarz(y.id)'),
    -- ayrilgan kun puli
    ('minus_kun_puli(int)', 'floor((COALESCE(y.summa, 0) + COALESCE(y.xona_summa, 0)) / v_kurs)',
                                'floor(chegirma_ulushi(y.id) * (COALESCE(y.summa, 0) + COALESCE(y.xona_summa, 0)) / v_kurs)'),
    -- qaytarilmagan ortiqcha pul hisobga qoʻshilsa, unga chegirma tegmaydi
    ('ortiqcha_hisobga(int,text)', '  RETURN v_ortiqcha;',
       E'  UPDATE chegirmalar SET chegirmasiz = chegirmasiz + v_ortiqcha\n   WHERE yotqizish_id = p_yotqizish AND bekor_vaqt IS NULL;\n\n  RETURN  v_ortiqcha;'),
    ('bemor_chiqar_ortiqcha_bilan(int,text,timestamptz)', '  RETURN v_ortiqcha;',
       E'  UPDATE chegirmalar SET chegirmasiz = chegirmasiz + v_ortiqcha\n   WHERE yotqizish_id = p_yotqizish AND bekor_vaqt IS NULL;\n\n  RETURN  v_ortiqcha;')
  ) AS t(fn, eski, yangi) LOOP
    v := pg_get_functiondef(('public.' || r.fn)::regprocedure);
    CONTINUE WHEN position(r.yangi in v) > 0;                   -- allaqachon almashgan
    n := (length(v) - length(replace(v, r.eski, ''))) / length(r.eski);
    IF n <> 1 THEN
      RAISE EXCEPTION 'TOʻXTATILDI: % funksiyasi kutilganidek emas (% ta mos joy). Hech narsa saqlanmadi.', r.fn, n;
    END IF;
    EXECUTE replace(v, r.eski, r.yangi);
  END LOOP;
END $$;

-- ------------------------------------------------------------
-- 4. BELGILASH VA BEKOR QILISH — faqat Admin
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION chegirma_ber(
  p_yotqizish int, p_turi text, p_qiymat numeric, p_sabab text, p_hamrohlar boolean DEFAULT false
) RETURNS TABLE (soni int, yangi_hisob numeric, yangi_qarz numeric, qaytadi numeric)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE y yotqizishlar%ROWTYPE; v_soni int := 0; v_jami numeric; v_nom text; v_id int;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin']::rol_turi[], 'bepul davolash yoki chegirma belgilash');
  IF COALESCE(btrim(p_sabab), '') = '' THEN
    RAISE EXCEPTION 'Sababini yozing: nega bepul yoki chegirma bilan davolanadi.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_turi IS NULL OR p_turi NOT IN ('bepul', 'foiz', 'summa') THEN
    RAISE EXCEPTION 'Chegirma turi notoʻgʻri.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_turi = 'bepul' THEN
    p_qiymat := NULL;
  ELSIF p_turi = 'foiz' THEN
    p_qiymat := round(p_qiymat, 2);
    IF p_qiymat IS NULL OR p_qiymat <= 0 OR p_qiymat >= 100 THEN
      RAISE EXCEPTION 'Foiz 0 dan katta, 100 dan kichik boʻlsin. Toʻliq tekin boʻlsa — "Bepul davolash"ni tanlang.'
        USING ERRCODE = 'check_violation';
    END IF;
  ELSE
    p_qiymat := round(p_qiymat);
    IF p_qiymat IS NULL OR p_qiymat <= 0 THEN
      RAISE EXCEPTION 'Chegirma summasi noldan katta boʻlishi kerak.' USING ERRCODE = 'check_violation';
    END IF;
    IF p_hamrohlar THEN
      RAISE EXCEPTION 'Summadagi chegirma har bir kishiga alohida belgilanadi.' USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  SELECT * INTO y FROM yotqizishlar t WHERE t.id = p_yotqizish FOR UPDATE;
  IF NOT FOUND OR y.holat <> 'yotmoqda' THEN
    RAISE EXCEPTION 'Bepul davolash va chegirma faqat yotgan bemorga belgilanadi — chiqib ketganning hisobi yakunlangan.'
      USING ERRCODE = 'check_violation';
  END IF;
  IF p_turi = 'summa' THEN
    v_jami := GREATEST(kurs_jami(p_yotqizish), hisob_toliq(p_yotqizish));
    IF v_jami > 0 AND p_qiymat >= v_jami THEN
      RAISE EXCEPTION 'Chegirma kurs narxidan (% soʻm) kam boʻlishi kerak. Toʻliq tekin boʻlsa — "Bepul davolash"ni tanlang.',
        pul_matn(v_jami) USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  v_nom := CASE p_turi WHEN 'bepul' THEN 'BEPUL DAVOLASH'
                       WHEN 'foiz' THEN 'CHEGIRMA ' || trim_scale(p_qiymat) || '%'
                       ELSE 'CHEGIRMA ' || pul_matn(p_qiymat) || ' soʻm' END;

  FOR v_id IN SELECT t.id FROM yotqizishlar t
               WHERE t.id = p_yotqizish
                  OR (p_hamrohlar AND t.asosiy_id = p_yotqizish AND t.holat = 'yotmoqda')
               ORDER BY t.id FOR UPDATE LOOP
    UPDATE chegirmalar c SET bekor_vaqt = now(), bekor_kim = joriy_fish(), bekor_sabab = 'almashtirildi: ' || v_nom
     WHERE c.yotqizish_id = v_id AND c.bekor_vaqt IS NULL;
    INSERT INTO chegirmalar (yotqizish_id, turi, qiymat, sabab, kim)
    VALUES (v_id, p_turi, p_qiymat, btrim(p_sabab), joriy_fish());
    UPDATE yotqizishlar u SET izoh = COALESCE(u.izoh || ' | ', '') ||
      format('%s belgilandi. Sabab: %s. Kim: %s', v_nom, btrim(p_sabab), joriy_fish())
     WHERE u.id = v_id;
    v_soni := v_soni + 1;
  END LOOP;

  RETURN QUERY SELECT v_soni, hisob(p_yotqizish), qarz(p_yotqizish), qaytariladi(p_yotqizish);
END $$;

CREATE OR REPLACE FUNCTION chegirma_bekor(p_yotqizish int, p_sabab text)
RETURNS TABLE (yangi_hisob numeric, yangi_qarz numeric)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_holat yotqizish_holati;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin']::rol_turi[], 'chegirmani bekor qilish');
  IF COALESCE(btrim(p_sabab), '') = '' THEN
    RAISE EXCEPTION 'Nega bekor qilinayotganini yozing.' USING ERRCODE = 'check_violation';
  END IF;
  SELECT t.holat INTO v_holat FROM yotqizishlar t WHERE t.id = p_yotqizish FOR UPDATE;
  IF v_holat IS DISTINCT FROM 'yotmoqda' THEN
    RAISE EXCEPTION 'Bemor chiqib ketgan — yakunlangan hisobning chegirmasi oʻzgartirilmaydi.' USING ERRCODE = 'check_violation';
  END IF;
  UPDATE chegirmalar c SET bekor_vaqt = now(), bekor_kim = joriy_fish(), bekor_sabab = btrim(p_sabab)
   WHERE c.yotqizish_id = p_yotqizish AND c.bekor_vaqt IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Bu bemorda chegirma yoʻq.' USING ERRCODE = 'check_violation';
  END IF;
  UPDATE yotqizishlar u SET izoh = COALESCE(u.izoh || ' | ', '') ||
    format('Bepul/chegirma bekor qilindi. Sabab: %s. Kim: %s', btrim(p_sabab), joriy_fish())
   WHERE u.id = p_yotqizish;
  RETURN QUERY SELECT hisob(p_yotqizish), qarz(p_yotqizish);
END $$;

-- ------------------------------------------------------------
-- 5. ROʻYXAT, CHEK, HISOBOT — oxiriga chegirma ustunlari qoʻshildi
-- ------------------------------------------------------------
CREATE OR REPLACE VIEW v_yotqizishlar WITH (security_invoker = on) AS
 SELECT y.id AS yotqizish_id,
    b.id AS bemor_id,
    b.familiya,
    b.ism,
    (b.familiya || ' '::text) || b.ism AS fish,
    b.otasining_ismi,
    b.tugilgan_sana,
    b.viloyat,
    b.tuman,
    b.mahalla,
    b.kocha,
    b.uy_raqami,
    b.kvartira,
    b.jins,
    b.telefon,
    b.chet_el,
    b.fuqaroligi,
    bemor_yoshi(b.*) AS yosh,
    y.roli,
    y.holat,
        CASE y.holat
            WHEN 'yotmoqda'::yotqizish_holati THEN 'Yotmoqda'::text
            WHEN 'chiqdi'::yotqizish_holati THEN 'Chiqdi'::text
            ELSE 'Bekor qilingan'::text
        END AS holat_matn,
    y.holat_turi,
        CASE y.holat_turi
            WHEN 'dam_olish'::text THEN 'Dam olmoqda'::text
            ELSE 'Davolanmoqda'::text
        END AS holat_turi_matn,
    y.davr_boshi,
    y.avvalgi_summa,
    y.dam_kunlik_narx,
    bo.id AS bolim_id,
    bo.nomi AS bolim,
    x.id AS xona_id,
    x.raqam AS xona,
    x.turi AS xona_turi,
    k.raqam AS koyka,
    y.koyka_id IS NOT NULL AS xonada,
    y.kirish_sana,
    y.kirish_vaqt,
    y.reja_chiqish,
    (y.haqiqiy_chiqish AT TIME ZONE 'Asia/Tashkent'::text)::date AS haqiqiy_chiqish,
    y.haqiqiy_chiqish AS haqiqiy_chiqish_vaqt,
    sutka_soni(y.kirish_vaqti, COALESCE(y.haqiqiy_chiqish, now())) AS yotgan_kun,
        CASE
            WHEN y.haqiqiy_chiqish IS NOT NULL THEN (y.haqiqiy_chiqish AT TIME ZONE 'Asia/Tashkent'::text)::date - y.reja_chiqish
            ELSE NULL::integer
        END AS reja_farqi,
    y.summa AS bemor_summa,
    y.xona_summa,
    y.avvalgi_summa + y.summa + y.xona_summa AS kurs_summa,
    hsb.umumiy,
    hsb.tolangan,
    GREATEST(0::numeric, hsb.umumiy - hsb.tolangan) AS qarz,
    GREATEST(0::numeric, hsb.umumiy - hsb.tolangan) > 0::numeric AS qarzdor,
    y.band_davri,
    y.izoh,
    y.asosiy_id,
    (ab.familiya || ' '::text) || ab.ism AS asosiy_fish,
    ( SELECT count(*) AS count
           FROM yotqizishlar h
          WHERE h.asosiy_id = y.id AND h.holat <> 'bekor'::yotqizish_holati) AS hamroh_soni,
    y.tashxis,
    y.dam_tugash,
    y.kurs_raqam,
    b.telefon_raqam,
    b.tugilgan_yil,
    y.kurs_oldin_kun,
    y.yarim_kun,
    yotgan_kunlar(y.yarim_kun, y.kirish_vaqti, COALESCE(y.haqiqiy_chiqish, now())) AS hisob_kun,
    y.reja_dam,
    y.reja_dam_tugash,
        CASE
            WHEN y.holat_turi = 'dam_olish'::text AND (y.toxtagan_kurs ->> 'roli'::text) = y.roli::text THEN (y.toxtagan_kurs ->> 'kun'::text)::integer
            ELSE NULL::integer
        END AS toxtagan_kun,
    -- 46: chegirma
    ch.turi AS chegirma_turi,
    ch.qiymat AS chegirma_qiymat,
    ch.sabab AS chegirma_sabab,
    ch.kim AS chegirma_kim,
    ch.yaratilgan AS chegirma_vaqti,
    ch.chegirmasiz AS chegirma_tegmaydi,
    tx.toliq AS toliq_hisob,
    tx.toliq - hsb.umumiy AS chegirma_puli
   FROM yotqizishlar y
     JOIN bemorlar b ON b.id = y.bemor_id
     LEFT JOIN koykalar k ON k.id = y.koyka_id
     LEFT JOIN xonalar x ON x.id = k.xona_id
     LEFT JOIN bolimlar bo ON bo.id = x.bolim_id
     LEFT JOIN yotqizishlar ay ON ay.id = y.asosiy_id
     LEFT JOIN bemorlar ab ON ab.id = ay.bemor_id
     CROSS JOIN LATERAL ( SELECT hisob(y.id) AS umumiy,
            tolangan(y.id) AS tolangan
         OFFSET 0) hsb
     LEFT JOIN chegirmalar ch ON ch.yotqizish_id = y.id AND ch.bekor_vaqt IS NULL
     CROSS JOIN LATERAL ( SELECT CASE WHEN ch.id IS NULL THEN hsb.umumiy
                                      ELSE hisob_toliq(y.id) END AS toliq
         OFFSET 0) tx;

DROP FUNCTION IF EXISTS chek(int);
CREATE OR REPLACE FUNCTION public.chek(p_tolov integer)
 RETURNS TABLE(chek_raqam text, tolov_id integer, tolov_vaqti timestamp with time zone, sana date, fish text, familiya text, ism text, yosh integer, telefon text, roli shaxs_roli, bolim text, xona text, koyka smallint, kirish_sana date, reja_chiqish date, kurs_kun integer, yotgan_kun numeric, kunlik numeric, kurs_summa numeric, xona_summa numeric, umumiy numeric, summa numeric, usuli tolov_usuli, tolangan numeric, qolgan_qarz numeric, kassir text, toliq_hisob numeric, chegirma_puli numeric, chegirma_turi text, chegirma_qiymat numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT
    'CHK-' || lpad(t.id::text, 6, '0'),
    t.id,
    t.yaratilgan,
    t.sana,

    b.familiya || ' ' || b.ism,
    b.familiya, b.ism,
    bemor_yoshi(b),
    b.telefon,
    y.roli,

    COALESCE(bo.nomi, '—'),
    COALESCE(x.raqam, '—'),
    k.raqam,

    y.kirish_sana,
    y.reja_chiqish,
    (SELECT qiymat::int FROM tariflar WHERE kalit = 'kurs_kun'),
    yotgan_kunlar(y.yarim_kun, y.kirish_vaqti, COALESCE(y.haqiqiy_chiqish, now())),

    CASE
      WHEN y.holat_turi = 'dam_olish' THEN y.dam_kunlik_narx
      WHEN (SELECT qiymat FROM tariflar WHERE kalit = 'kurs_kun') > 0
        THEN round((y.summa + y.xona_summa)
                   / (SELECT qiymat FROM tariflar WHERE kalit = 'kurs_kun'))
    END,
    kurs_jami(y.id),
    y.xona_summa,
    hisob(y.id),
    t.summa,
    t.usuli,
    tolangan(y.id),
    qarz(y.id),
    COALESCE(t.kim, '—'),
    hisob_toliq(y.id),
    hisob_toliq(y.id) - hisob(y.id),
    ch.turi, ch.qiymat
  FROM tolovlar t
    JOIN yotqizishlar y ON y.id = t.yotqizish_id
    JOIN bemorlar b     ON b.id = y.bemor_id
    LEFT JOIN koykalar k ON k.id = y.koyka_id
    LEFT JOIN xonalar x  ON x.id = k.xona_id
    LEFT JOIN bolimlar bo ON bo.id = x.bolim_id
    LEFT JOIN chegirmalar ch ON ch.yotqizish_id = y.id AND ch.bekor_vaqt IS NULL
  WHERE t.id = p_tolov;
$function$;

DROP FUNCTION IF EXISTS hisobot_bemorlar(date, date);
CREATE OR REPLACE FUNCTION public.hisobot_bemorlar(p_dan date, p_gacha date)
 RETURNS TABLE(yotqizish_id integer, fish text, telefon text, jins jins_turi, roli shaxs_roli, bolim text, xona text, kirish_sana date, reja_chiqish date, haqiqiy_chiqish date, yotgan_kun numeric, holat yotqizish_holati, kurs_summa numeric, umumiy numeric, tolangan numeric, qarz numeric, ortiqcha numeric, tashxis text, toliq_hisob numeric, chegirma_puli numeric, chegirma_turi text, chegirma_qiymat numeric, chegirma_sabab text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT
    y.id,
    b.familiya || ' ' || b.ism,
    b.telefon, b.jins, y.roli,
    COALESCE(bo.nomi, '—'),
    COALESCE(x.raqam, '—'),
    y.kirish_sana, y.reja_chiqish,
    (y.haqiqiy_chiqish AT TIME ZONE 'Asia/Tashkent')::date,
    yotgan_kunlar(y.yarim_kun, y.kirish_vaqti, COALESCE(y.haqiqiy_chiqish, now())),
    y.holat,
    y.summa + y.xona_summa,
    hisob(y.id), tolangan(y.id), qarz(y.id),
    ortiqcha(y.id),
    y.tashxis,
    CASE WHEN ch.id IS NULL THEN hisob(y.id) ELSE hisob_toliq(y.id) END,
    CASE WHEN ch.id IS NULL THEN 0 ELSE hisob_toliq(y.id) - hisob(y.id) END,
    ch.turi, ch.qiymat, ch.sabab
  FROM yotqizishlar y
    JOIN bemorlar b       ON b.id = y.bemor_id
    LEFT JOIN koykalar k  ON k.id = y.koyka_id
    LEFT JOIN xonalar x   ON x.id = k.xona_id
    LEFT JOIN bolimlar bo ON bo.id = x.bolim_id
    LEFT JOIN chegirmalar ch ON ch.yotqizish_id = y.id AND ch.bekor_vaqt IS NULL
  WHERE y.holat <> 'bekor'
    AND y.kirish_sana <= p_gacha
    AND COALESCE((y.haqiqiy_chiqish AT TIME ZONE 'Asia/Tashkent')::date,
                 y.reja_chiqish) >= p_dan
  ORDER BY y.kirish_sana DESC, b.familiya;
$function$;

-- DROP dan keyin huquqlar qayta beriladi
REVOKE ALL ON FUNCTION chek(int), hisobot_bemorlar(date, date),
  chegirma_ber(int, text, numeric, text, boolean), chegirma_bekor(int, text) FROM PUBLIC;
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['authenticated', 'service_role'] LOOP
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION chek(int), hisobot_bemorlar(date, date),
        chegirma_ber(int, text, numeric, text, boolean), chegirma_bekor(int, text),
        hisob(int), hisob_toliq(int), chegirmali(int, numeric), chegirma_ulushi(int) TO %I', r);
    END IF;
  END LOOP;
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
  SELECT count(*) INTO v_farq FROM oldingi_46 o JOIN yotqizishlar y ON y.id = o.id
   WHERE (o.hisob, o.tolangan, o.qarz, o.qaytariladi, o.ortiqcha, o.yozuv) IS DISTINCT FROM
         (hisob(y.id), tolangan(y.id), qarz(y.id), qaytariladi(y.id), ortiqcha(y.id), to_jsonb(y));
  SELECT count(*) INTO v_eski FROM oldingi_46;
  SELECT count(*) INTO v_yangi FROM yotqizishlar;
  IF v_farq > 0 OR v_eski <> v_yangi THEN
    RAISE EXCEPTION 'TOʻXTATILDI: % ta bemorning hisobi oʻzgardi. Hech narsa saqlanmadi.', v_farq;
  END IF;
END $$;

COMMIT;
NOTIFY pgrst, 'reload schema';
SELECT 'TAYYOR: hammasi oʻzgarishsiz' AS natija;
