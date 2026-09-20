-- ============================================================
--  31_davr_boshi_tuzatish.sql — DAVR_BOSHI KIRISH SANASIGA TENG
--  BO'LISHI KERAK, BUGUNGA EMAS
--  01..30 dan KEYIN. Idempotent.
--
--  MUAMMO
--    28_dam_olish.sql "davr_boshi" ustunini qo'shdi va uning
--    DEFAULT qiymatini current_date (bugun) qilib belgiladi —
--    bu YANGI qator uchun umumiy xavfsizlik zaxirasi edi.
--
--    Lekin bemor_joylashtir() (bemor/farzand/qarovchi qabul
--    qilinadigan YAGONA joy) qayta yozilganda "davr_boshi" INSERT
--    ustunlar roʻyxatiga QOʻSHILMAY qolib ketdi. Natijada:
--
--      Bemor haqiqatda 3 kun oldin kelgan boʻlsa-yu, uni tizimga
--      BUGUN kiritib, "Kirish sanasi"ni orqaga (3 kun oldingiga)
--      qoʻysa — kirish_sana toʻgʻri saqlanadi, lekin davr_boshi
--      ustuni DEFAULT boʻyicha BUGUNGA (current_date) yozilib
--      qoladi, kirish_sanaga emas.
--
--      hisob() esa endi kunlarni ANIQ "davr_boshi"dan hisoblaydi
--      (28_dam_olish.sql), kirish_sanadan emas. Shuning uchun
--      bunday bemorning hisobi "bugun kelgandek" 1-kundan
--      boshlab hisoblanardi — aslida kelgan kunidan (3 kun oldin)
--      boshlab hisoblanishi kerak edi.
--
--  YECHIM
--    1. bemor_joylashtir() qayta yoziladi — TASHQI SIGNATURASI
--       O'ZGARMAYDI, faqat INSERT endi davr_boshi = p_kirish
--       (kirish sanasi bilan bir xil) qilib yozadi — xuddi
--       28-fayl eski qatorlarni orqaga qarab tuzatgani kabi.
--    2. Allaqachon shu xato bilan yozilgan qatorlar (agar
--       28_dam_olish.sql ishga tushirilgandan beri shunday
--       bemor qo'shilgan bo'lsa) — bir martalik tuzatish bilan
--       orqaga qaytariladi. Faqat HALI BIRON BOSQICH ALMASHISH
--       (dam olish/qarovchi aylanishi) BO'LMAGAN yozuvlarga
--       tegadi (avvalgi_summa=0 VA holat_turi='davolanish') —
--       bunday yozuvda davr_boshi hech qachon kirish_sanadan
--       farq qilishi mumkin emas edi, farq qilsa — bu aynan
--       shu xato izi.
-- ============================================================

-- ------------------------------------------------------------
-- OLDINGI FAYLLAR TEKSHIRUVI
-- ------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname='public' AND p.proname='bolim_narxlari_ornatildi') THEN
    RAISE EXCEPTION 'Avval 30_bolim_narxlari.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 1. BEMOR_JOYLASHTIR — davr_boshi endi kirish sanasi bilan
--    bir xil yoziladi (30_bolim_narxlari.sql dagi variantni
--    SUPERSEDE qiladi; boshqa hech narsa o'zgarmaydi).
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
  v_xona int; v_bolim smallint; v_mavjud int; v_raqam text;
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

  -- ⭐ Xona puli: faqat mustaqil bemor toʻlaydi.
  --    Farzand va qarovchi — 0 (bemor xonani ular uchun ham band qilgan).
  --    Shu yerda topilgan xonaning boʻlimi narx_hisobla()ga ham beriladi.
  IF p_koyka IS NOT NULL AND p_roli = 'bemor' THEN
    SELECT k.xona_id INTO v_xona FROM koykalar k WHERE k.id = p_koyka;
    v_xona_summa := xona_narxi(v_xona);
  END IF;

  IF v_xona IS NOT NULL THEN
    SELECT bolim_id INTO v_bolim FROM xonalar WHERE id = v_xona;
  END IF;

  v_summa := narx_hisobla(p_yosh, p_chet_el, p_roli, v_bolim);

  -- ⭐ davr_boshi = kirish sanasi. Bemor haqiqatda ilgari kelib,
  --    tizimga KECHROQ (masalan 3 kun keyin) kiritilsa ham,
  --    kunlik hisob aynan kelgan kunidan boshlab yurishi kerak —
  --    tizimga YOZILGAN kunidan emas (31_davr_boshi_tuzatish.sql).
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
-- 2. ORQAGA QARAB TUZATISH — allaqachon xato bilan yozilgan
--    qatorlar boʻlsa (28_dam_olish.sql ishga tushganidan beri
--    qoʻshilgan bemorlar). Faqat HALI hech qanday bosqich
--    almashtirmagan (avvalgi_summa=0, holat_turi='davolanish')
--    qatorlarga tegadi — bunday qatorda davr_boshi kirish_sanadan
--    farq qilishi mumkin EMAS edi, farq qilsa aynan shu xato.
--    Bosqich almashtirgan qatorlarga (dam olish, qarovchi
--    aylanishi) TEGILMAYDI — ularda davr_boshi ATAYLAB
--    kirish_sanadan boshqacha (bosqich boshlangan kun).
-- ------------------------------------------------------------
UPDATE yotqizishlar
   SET davr_boshi = kirish_sana
 WHERE avvalgi_summa = 0
   AND holat_turi = 'davolanish'
   AND davr_boshi <> kirish_sana;

-- ------------------------------------------------------------
-- 3. BELGI FUNKSIYASI (07_tekshirish.sql shu orqali biladi)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION davr_boshi_tuzatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

-- ------------------------------------------------------------
-- 4. anon hech narsaga tegmasin
-- ------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

-- ------------------------------------------------------------
-- 5. TEKSHIRUV
-- ------------------------------------------------------------
SELECT
  CASE WHEN EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                      WHERE n.nspname='public' AND p.proname='davr_boshi_tuzatildi')
       THEN 'toʻgʻri' ELSE 'XATO' END AS "tuzatish qo'llandi",
  (SELECT count(*) FROM yotqizishlar WHERE holat='yotmoqda' AND davr_boshi <> kirish_sana
                                        AND avvalgi_summa = 0 AND holat_turi='davolanish')
    AS "hali ham farqli qatorlar (0 bo'lishi kerak)";
