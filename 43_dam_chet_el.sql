-- ============================================================
--  43_dam_chet_el.sql — CHET EL FUQAROSIGA DAM OLISH QOʻSHIMCHASI
--  42 dan KEYIN ishga tushiriladi. Idempotent.
--
--  Dam olish narxi (xona_turlari.dam_olish_narxi) hammaga bir xil edi.
--  Endi chet el fuqarosiga kuniga tariflar.dam_chet_el qoʻshiladi:
--  215 000 + 30 000 = 245 000. 0 qilinsa — farq yoʻq.
--
--  Faqat YANGI dam olishlarga ishlaydi. Hozir dam olayotganlarning
--  yozilgan narxi va hech kimning hisobi oʻzgarmaydi.
-- ============================================================
BEGIN;
SET LOCAL lock_timeout = '10s';

DO $$
BEGIN
  IF to_regprocedure('public.talablar_2_ornatildi()') IS NULL THEN
    RAISE EXCEPTION 'Avval 42_mijoz_talablari_2.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

DROP TABLE IF EXISTS pg_temp.oldingi_43;
CREATE TEMP TABLE oldingi_43 ON COMMIT DROP AS
SELECT y.id, hisob(y.id) AS hisob, tolangan(y.id) AS tolangan, to_jsonb(y) AS yozuv
  FROM yotqizishlar y;

INSERT INTO tariflar (kalit, qiymat, izoh)
VALUES ('dam_chet_el', 30000, 'Chet el fuqarosi dam olganda kunlik narxga qoʻshimcha. 0 = qoʻshimcha yoʻq.')
ON CONFLICT (kalit) DO NOTHING;

-- Xona turidagi kunlik dam olish narxi (narx belgilanmagan boʻlsa — qoʻshimcha ham yoʻq)
CREATE OR REPLACE FUNCTION dam_narxi(p_turi text, p_chet_el boolean) RETURNS numeric
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT t.dam_olish_narxi + CASE WHEN p_chet_el AND t.dam_olish_narxi > 0
           THEN COALESCE((SELECT qiymat FROM tariflar WHERE kalit = 'dam_chet_el'), 0) ELSE 0 END
    FROM xona_turlari t WHERE t.nomi = p_turi
$$;
REVOKE ALL ON FUNCTION dam_narxi(text, boolean) FROM PUBLIC;

-- Narx olinadigan uchta joy: dam olishga oʻtkazish, oʻtgan kunni belgilash, xona almashtirish
DO $$
DECLARE r record; d text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      ('public.holat_ozgartir(int,text,date,date,date)',
       'SELECT t.dam_olish_narxi INTO v_yangi_dam_kunlik FROM xona_turlari t WHERE t.nomi = v_turi;',
       'v_yangi_dam_kunlik := dam_narxi(v_turi, (SELECT b.chet_el FROM bemorlar b WHERE b.id = y.bemor_id));'),
      ('public.dam_kun_belgila(int,date,boolean,text)',
       'SELECT x.turi, t.dam_olish_narxi INTO v_turi, v_narx',
       'SELECT x.turi, dam_narxi(x.turi, (SELECT b.chet_el FROM bemorlar b WHERE b.id = y.bemor_id)) INTO v_turi, v_narx'),
      ('public.koyka_biriktir(int,int)',
       'SELECT t.dam_olish_narxi INTO v_d FROM xona_turlari t WHERE t.nomi = v_yangi_turi;',
       'v_d := dam_narxi(v_yangi_turi, v_chet);')
    ) t(fn, eski, yangi)
  LOOP
    d := pg_get_functiondef(r.fn::regprocedure);
    CONTINUE WHEN position('dam_narxi(' in d) > 0;
    IF position(r.eski in d) = 0 THEN
      RAISE EXCEPTION '% kutilganidek emas — oʻzgartirilmadi.', r.fn;
    END IF;
    EXECUTE replace(d, r.eski, r.yangi);
  END LOOP;
END $$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.dam_narxi(text, boolean) FROM anon';
  END IF;
END $$;

DO $$
DECLARE v_farq int; v_eski int; v_yangi int;
BEGIN
  SELECT count(*) INTO v_farq FROM oldingi_43 o JOIN yotqizishlar y ON y.id = o.id
   WHERE (o.hisob, o.tolangan, o.yozuv) IS DISTINCT FROM (hisob(y.id), tolangan(y.id), to_jsonb(y));
  SELECT count(*) INTO v_eski FROM oldingi_43;
  SELECT count(*) INTO v_yangi FROM yotqizishlar;
  IF v_farq > 0 OR v_eski <> v_yangi THEN
    RAISE EXCEPTION 'TOʻXTATILDI: % ta bemorning hisobi oʻzgardi. Hech narsa saqlanmadi.', v_farq;
  END IF;
END $$;

COMMIT;
NOTIFY pgrst, 'reload schema';
SELECT 'TAYYOR: hammasi oʻzgarishsiz' AS natija;
