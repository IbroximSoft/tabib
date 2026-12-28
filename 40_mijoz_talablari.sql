-- ============================================================
--  40_mijoz_talablari.sql
--  01 … 39 dan KEYIN ishga tushiriladi. Qayta ishga tushirsa ham
--  zarar qilmaydi.
--
--  MAVJUD MAʼLUMOTLARGA TEGMAYDI. Fayl boshida hamma bemorning
--  hisobi, toʻlangani va yoshi eslab qolinadi, oxirida qayta
--  solishtiriladi. Bittasi ham farq qilsa — hammasi bekor boʻladi
--  (bitta tranzaksiya) va baza avvalgi holicha qoladi.
--
--  NIMA QOʻSHILADI
--    1. Tugʻilgan yil — aniq sanasiz kiritish
--    2. Ism, familiya va maʼlumotlarni tahrirlash
--    3. Toʻlov usulini tuzatish (naqd / karta / oʻtkazma)
--    4. Oʻtib ketgan kunni "dam olish" deb belgilash va bekor qilish
--    5. Xonasiz bemor joylashtirilganda narx xonaga qarab olinadi
--    6. Chekdagi "Jami" — xona almashgan bemorda ham toʻgʻri
--    7. Toʻlovlar va qarzdorlar roʻyxatida otasining ismi
-- ============================================================
BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.telefon_qidiruv_ornatildi()') IS NULL THEN
    RAISE EXCEPTION 'Avval 39_telefon_qidiruv.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

-- ---- solishtirish uchun nusxa ----
DROP TABLE IF EXISTS pg_temp.oldingi_40;
CREATE TEMP TABLE oldingi_40 ON COMMIT DROP AS
SELECT y.id, hisob(y.id) AS hisob, tolangan(y.id) AS tolangan,
       bemor_yoshi(b) AS yosh, md5(y::text) AS yozuv
  FROM yotqizishlar y JOIN bemorlar b ON b.id = y.bemor_id;

-- ------------------------------------------------------------
-- 1. TUGʻILGAN YIL
--    Aniq sana boʻlsa — u ustun turadi. Yosh avvalgidek faqat
--    yilga qarab: joriy yil − tugʻilgan yil.
-- ------------------------------------------------------------
ALTER TABLE bemorlar ADD COLUMN IF NOT EXISTS tugilgan_yil smallint;

CREATE OR REPLACE FUNCTION bemor_yoshi(b bemorlar) RETURNS int
LANGUAGE sql STABLE AS $$
  SELECT COALESCE(
    (date_part('year', now() AT TIME ZONE 'Asia/Tashkent')
      - COALESCE(date_part('year', b.tugilgan_sana), b.tugilgan_yil))::int,
    b.yosh)
$$;

CREATE OR REPLACE FUNCTION tugilgan_yil_tekshir(p_yil int) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
BEGIN
  IF p_yil IS NOT NULL
     AND p_yil NOT BETWEEN 1900 AND date_part('year', bugun_tosh())::int THEN
    RAISE EXCEPTION 'Tugʻilgan yil notoʻgʻri: %', p_yil USING ERRCODE = 'check_violation';
  END IF;
END $$;

-- Roʻyxatga olishda chaqiriladi: faqat yilni yozadi, boshqasiga tegmaydi
CREATE OR REPLACE FUNCTION tugilgan_yil_yoz(p_yotqizish int, p_yil int) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator']::rol_turi[],
                        'bemor maʼlumotlarini yozish');
  PERFORM tugilgan_yil_tekshir(p_yil);
  UPDATE bemorlar SET tugilgan_yil = p_yil
   WHERE id = (SELECT bemor_id FROM yotqizishlar WHERE id = p_yotqizish);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Yotqizish topilmadi.' USING ERRCODE = 'check_violation';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 2. ISM-FAMILIYA VA MAʼLUMOTLARNI TAHRIRLASH
--    Formadagi qiymat aynan yoziladi: boʻshatilgan maydon
--    boʻshaydi. Narxga tegmaydi. Ism oʻzgarsa izohda iz qoladi.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION bemor_tahrir(
  p_yotqizish int, p_familiya text, p_ism text,
  p_otasining_ismi text DEFAULT NULL, p_tugilgan_sana date DEFAULT NULL,
  p_tugilgan_yil int DEFAULT NULL, p_viloyat text DEFAULT NULL,
  p_tuman text DEFAULT NULL, p_mahalla text DEFAULT NULL,
  p_kocha text DEFAULT NULL, p_uy_raqami text DEFAULT NULL,
  p_kvartira text DEFAULT NULL, p_fuqaroligi text DEFAULT NULL
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE b bemorlar%ROWTYPE; v_f text := btrim(p_familiya); v_i text := btrim(p_ism);
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','administrator']::rol_turi[],
                        'bemor maʼlumotlarini tahrirlash');
  IF COALESCE(v_f, '') = '' OR COALESCE(v_i, '') = '' THEN
    RAISE EXCEPTION 'Familiya va ism boʻsh boʻlmasin.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_tugilgan_sana > bugun_tosh() THEN
    RAISE EXCEPTION 'Tugʻilgan sana kelajakda boʻlishi mumkin emas.' USING ERRCODE = 'check_violation';
  END IF;
  PERFORM tugilgan_yil_tekshir(p_tugilgan_yil);

  SELECT * INTO b FROM bemorlar
   WHERE id = (SELECT bemor_id FROM yotqizishlar WHERE id = p_yotqizish) FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Yotqizish topilmadi.' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE bemorlar SET
    familiya       = v_f,
    ism            = v_i,
    otasining_ismi = NULLIF(btrim(p_otasining_ismi), ''),
    tugilgan_sana  = p_tugilgan_sana,
    tugilgan_yil   = CASE WHEN p_tugilgan_sana IS NULL THEN p_tugilgan_yil END,
    yosh           = COALESCE(b.yosh, bemor_yoshi(b)),   -- sana oʻchirilsa yosh yoʻqolmasin
    viloyat        = NULLIF(btrim(p_viloyat), ''),
    tuman          = NULLIF(btrim(p_tuman), ''),
    mahalla        = NULLIF(btrim(p_mahalla), ''),
    kocha          = NULLIF(btrim(p_kocha), ''),
    uy_raqami      = NULLIF(btrim(p_uy_raqami), ''),
    kvartira       = NULLIF(btrim(p_kvartira), ''),
    fuqaroligi     = COALESCE(NULLIF(btrim(p_fuqaroligi), ''), b.fuqaroligi)
  WHERE id = b.id;

  IF (b.familiya, b.ism) IS DISTINCT FROM (v_f, v_i) THEN
    UPDATE yotqizishlar SET izoh = COALESCE(izoh || ' | ', '') ||
      format('Ism tuzatildi: %s %s → %s %s. Kim: %s', b.familiya, b.ism, v_f, v_i, joriy_fish())
    WHERE id = p_yotqizish;
  END IF;
END $$;

-- ------------------------------------------------------------
-- 3. TOʻLOV USULINI TUZATISH
--    Summa, sana va chek raqami oʻzgarmaydi. Eski usul, kim va
--    qachon tuzatgani toʻlov izohida qoladi.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION tolov_usul_tuzat(p_tolov int, p_usuli tolov_usuli) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_eski tolov_usuli;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','buxgalter']::rol_turi[],
                        'toʻlov usulini tuzatish');
  SELECT usuli INTO v_eski FROM tolovlar WHERE id = p_tolov FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Toʻlov topilmadi.' USING ERRCODE = 'check_violation';
  END IF;
  IF p_usuli IS NULL OR p_usuli = v_eski THEN RETURN; END IF;

  UPDATE tolovlar SET usuli = p_usuli,
    izoh = COALESCE(izoh || ' | ', '') ||
      format('Usul tuzatildi: %s → %s (%s, %s)', v_eski, p_usuli, joriy_fish(),
             to_char(now() AT TIME ZONE 'Asia/Tashkent', 'DD.MM.YYYY HH24:MI'))
  WHERE id = p_tolov;
END $$;

-- ------------------------------------------------------------
-- 4. OʻTIB KETGAN KUNNI "DAM OLISH" DEB BELGILASH
--    Davolanish davom etaveradi, kurs yangidan boshlanmaydi.
--    Belgilangan har bir kun uchun:
--      · davolanish hisobidan bitta sutka chiqadi
--        (davr_boshi_vaqti 24 soat oldinga suriladi)
--      · oʻrniga xona turining kunlik dam olish narxi qoʻshiladi
--        (avvalgi_summa ga)
--    Hisob funksiyalari oʻzgarmaydi. "bosqich" — qaysi kurs va
--    xonada belgilangani; bosqich almashgach bekor qilib boʻlmaydi.
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dam_kunlari (
  id            serial PRIMARY KEY,
  yotqizish_id  int NOT NULL REFERENCES yotqizishlar(id) ON DELETE CASCADE,
  sana          date NOT NULL,
  narx          numeric(12,0) NOT NULL CHECK (narx > 0),
  bosqich       text NOT NULL,
  kim           text,
  yaratilgan    timestamptz NOT NULL DEFAULT now(),
  bekor_vaqt    timestamptz,
  bekor_kim     text
);
CREATE UNIQUE INDEX IF NOT EXISTS dam_kunlari_uniq
  ON dam_kunlari (yotqizish_id, sana) WHERE bekor_vaqt IS NULL;

ALTER TABLE dam_kunlari ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS korish ON dam_kunlari;
CREATE POLICY korish ON dam_kunlari FOR SELECT
  USING ((SELECT joriy_rol()) IS NOT NULL);
GRANT SELECT ON dam_kunlari TO authenticated;

CREATE OR REPLACE FUNCTION dam_bosqich(y yotqizishlar) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT concat_ws('/', y.roli, y.holat_turi, y.kurs_raqam, y.kurs_oldin_kun)
$$;

CREATE OR REPLACE FUNCTION dam_kun_belgila(p_yotqizish int, p_sana date)
RETURNS TABLE (narx numeric, yangi_hisob numeric)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  y yotqizishlar%ROWTYPE; v_narx numeric; v_turi text; v_soni int; v_asl timestamptz;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','buxgalter']::rol_turi[],
                        'dam olish kunini belgilash');
  SELECT * INTO y FROM yotqizishlar WHERE id = p_yotqizish FOR UPDATE;
  IF NOT FOUND OR y.holat <> 'yotmoqda' THEN
    RAISE EXCEPTION 'Yotqizish topilmadi yoki bemor chiqib ketgan.' USING ERRCODE = 'check_violation';
  END IF;
  IF y.roli <> 'bemor' OR y.koyka_id IS NULL THEN
    RAISE EXCEPTION 'Bu amal faqat xonada yotgan asosiy bemorga qoʻllanadi.' USING ERRCODE = 'check_violation';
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
    RAISE EXCEPTION '% allaqachon dam olish kuni deb belgilangan.', to_char(p_sana, 'DD.MM.YYYY')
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
    RAISE EXCEPTION 'Dam olish kunlari yotgan sutkalardan koʻp boʻla olmaydi.' USING ERRCODE = 'check_violation';
  END IF;

  SELECT x.turi, t.dam_olish_narxi INTO v_turi, v_narx
    FROM koykalar k JOIN xonalar x ON x.id = k.xona_id
    LEFT JOIN xona_turlari t ON t.nomi = x.turi WHERE k.id = y.koyka_id;
  IF COALESCE(v_narx, 0) <= 0 THEN
    RAISE EXCEPTION 'Bu xona turi ("%") uchun kunlik dam olish narxi belgilanmagan. Sozlamalardan kiriting.', v_turi
      USING ERRCODE = 'check_violation';
  END IF;

  INSERT INTO dam_kunlari (yotqizish_id, sana, narx, bosqich, kim)
  VALUES (y.id, p_sana, v_narx, dam_bosqich(y), joriy_fish());

  UPDATE yotqizishlar SET
    avvalgi_summa    = avvalgi_summa + v_narx,
    davr_boshi_vaqti = davr_boshi_vaqti + interval '24 hours',
    izoh = COALESCE(izoh || ' | ', '') ||
      format('%s — dam olish kuni deb belgilandi (%s soʻm). Kim: %s',
             to_char(p_sana, 'DD.MM.YYYY'), pul_matn(v_narx), joriy_fish())
  WHERE id = y.id;

  RETURN QUERY SELECT v_narx, hisob(p_yotqizish);
END $$;

CREATE OR REPLACE FUNCTION dam_kun_bekor(p_id int) RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE d dam_kunlari%ROWTYPE; y yotqizishlar%ROWTYPE;
BEGIN
  PERFORM huquq_tekshir(ARRAY['super_admin','buxgalter']::rol_turi[],
                        'dam olish kunini bekor qilish');
  SELECT * INTO y FROM yotqizishlar
   WHERE id = (SELECT yotqizish_id FROM dam_kunlari WHERE id = p_id) FOR UPDATE;
  SELECT * INTO d FROM dam_kunlari WHERE id = p_id AND bekor_vaqt IS NULL FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Belgi topilmadi yoki allaqachon bekor qilingan.' USING ERRCODE = 'check_violation';
  END IF;
  IF y.holat <> 'yotmoqda' OR d.bosqich <> dam_bosqich(y) THEN
    RAISE EXCEPTION 'Shundan keyin bosqich yoki xona almashgan (yoki bemor chiqqan) — bu kunni endi bekor qilib boʻlmaydi.'
      USING ERRCODE = 'check_violation';
  END IF;

  UPDATE dam_kunlari SET bekor_vaqt = now(), bekor_kim = joriy_fish() WHERE id = p_id;
  UPDATE yotqizishlar SET
    avvalgi_summa    = avvalgi_summa - d.narx,
    davr_boshi_vaqti = davr_boshi_vaqti - interval '24 hours',
    izoh = COALESCE(izoh || ' | ', '') ||
      format('%s — dam olish belgisi bekor qilindi. Kim: %s',
             to_char(d.sana, 'DD.MM.YYYY'), joriy_fish())
  WHERE id = y.id;
  RETURN hisob(y.id);
END $$;

-- ------------------------------------------------------------
-- 5. XONASIZ BEMOR BIRINCHI MARTA JOYLASHTIRILGANDA
--    Ilgari faqat xona puli qoʻshilardi, kurs narxi esa umumiy
--    tarifda qolardi (boʻlim narxi va qarovchining xona narxi
--    olinmasdi). Allaqachon joylashganlarga tegmaydi.
-- ------------------------------------------------------------
DO $$
DECLARE d text; eski text; yangi text;
BEGIN
  d := pg_get_functiondef('public.koyka_biriktir(int,int)'::regprocedure);
  IF position('40: birinchi joylashtirish' in d) > 0 THEN RETURN; END IF;
  eski := '    UPDATE yotqizishlar SET koyka_id = p_koyka WHERE id = p_yotqizish;
    IF p_koyka IS NOT NULL AND y.roli = ''bemor'' THEN';
  yangi := '    UPDATE yotqizishlar SET koyka_id = p_koyka WHERE id = p_yotqizish;
    -- 40: birinchi joylashtirish — narx boʻlim va xona turiga qarab
    IF p_koyka IS NOT NULL AND y.holat_turi = ''davolanish'' THEN
      UPDATE yotqizishlar SET summa = (
        SELECT narx_hisobla(bemor_yoshi(b), b.chet_el, y.roli, x.bolim_id, x.turi)
          FROM bemorlar b, koykalar k JOIN xonalar x ON x.id = k.xona_id
         WHERE b.id = y.bemor_id AND k.id = p_koyka)
       WHERE id = p_yotqizish;
    END IF;
    IF p_koyka IS NOT NULL AND y.roli = ''bemor'' THEN';
  IF position(eski in d) = 0 THEN
    RAISE EXCEPTION 'koyka_biriktir kutilganidek emas — oʻzgartirilmadi.';
  END IF;
  EXECUTE replace(d, eski, yangi);
END $$;

-- ------------------------------------------------------------
-- 6. CHEKDAGI "JAMI"
--    Xona almashgan bemorda: oldingi kunlar + kursning QOLGAN
--    qismi (toʻliq kurs qayta qoʻshilmaydi). Chiqib ketganda —
--    yakuniy hisob.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION kurs_jami(p_yotqizish int) RETURNS numeric
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT CASE
    WHEN y.haqiqiy_chiqish IS NOT NULL THEN y.summa + y.xona_summa
    WHEN k.kun > 0 AND y.kurs_oldin_kun > 0 THEN
      y.avvalgi_summa + round((y.summa + y.xona_summa)
                              * GREATEST(0, k.kun - y.kurs_oldin_kun) / k.kun)
    ELSE y.avvalgi_summa + y.summa + y.xona_summa END
  FROM yotqizishlar y
  LEFT JOIN (SELECT qiymat AS kun FROM tariflar WHERE kalit = 'kurs_kun') k ON true
  WHERE y.id = p_yotqizish
$$;

DO $$
DECLARE d text; eski text := 'y.avvalgi_summa + y.summa + y.xona_summa,';
BEGIN
  d := pg_get_functiondef('public.chek(int)'::regprocedure);
  IF position('kurs_jami(' in d) > 0 THEN RETURN; END IF;
  IF position(eski in d) = 0 THEN
    RAISE EXCEPTION 'chek() kutilganidek emas — oʻzgartirilmadi.';
  END IF;
  EXECUTE replace(d, eski, 'kurs_jami(y.id),');
END $$;

-- ------------------------------------------------------------
-- 7. KOʻRINISHLARGA USTUN QOʻSHISH (oxiriga; borlari oʻzgarmaydi)
-- ------------------------------------------------------------
DO $$
DECLARE r record; d text; poz int;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      ('v_yotqizishlar', 'tugilgan_yil',   'b.tugilgan_yil'),
      ('v_yotqizishlar', 'kurs_oldin_kun', 'y.kurs_oldin_kun'),
      ('v_tolovlar',     'otasining_ismi', 'b.otasining_ismi'),
      ('v_qarzdorlar',   'otasining_ismi', 'b.otasining_ismi')) t(korinish, ustun, ifoda)
  LOOP
    CONTINUE WHEN EXISTS (SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = r.korinish AND column_name = r.ustun);
    d := pg_get_viewdef(('public.' || r.korinish)::regclass, true);
    poz := position(E'\n   FROM ' in d);
    IF poz = 0 THEN
      RAISE EXCEPTION '% taʼrifi kutilganidek emas — oʻzgartirilmadi.', r.korinish;
    END IF;
    EXECUTE format('CREATE OR REPLACE VIEW public.%I WITH (security_invoker = on) AS ', r.korinish)
      || rtrim(substr(d, 1, poz - 1) || E',\n    ' || r.ifoda || substr(d, poz), E'; \n');
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION mijoz_talablari_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

-- ------------------------------------------------------------
-- HIMOYA: birorta bemorning yozuvi, hisobi, toʻlangani yoki yoshi
-- oʻzgargan boʻlsa — xato beriladi va HAMMASI bekor boʻladi
-- ------------------------------------------------------------
DO $$
DECLARE v_farq int; v_eski int; v_yangi int;
BEGIN
  SELECT count(*) INTO v_farq
    FROM oldingi_40 o JOIN yotqizishlar y ON y.id = o.id JOIN bemorlar b ON b.id = y.bemor_id
   WHERE (o.hisob, o.tolangan, o.yosh, o.yozuv)
         IS DISTINCT FROM (hisob(y.id), tolangan(y.id), bemor_yoshi(b), md5(y::text));
  SELECT count(*) INTO v_eski FROM oldingi_40;
  SELECT count(*) INTO v_yangi FROM yotqizishlar;
  IF v_farq > 0 OR v_eski <> v_yangi THEN
    RAISE EXCEPTION 'TOʻXTATILDI: % ta bemorning maʼlumoti oʻzgardi. Hech narsa saqlanmadi.', v_farq;
  END IF;
END $$;

SELECT count(*) AS "tekshirilgan yozuvlar", 'hammasi oʻzgarishsiz' AS "natija" FROM oldingi_40;

COMMIT;
