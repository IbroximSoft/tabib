-- ============================================================
--  39_telefon_qidiruv.sql — TELEFON BOʻYICHA TEZ QIDIRUV
--  01 … 38 dan KEYIN ishga tushiriladi. Idempotent.
--
--  MUAMMO
--    Telefon raqami har xil yozilgan: "+998 932469551",
--    "+998 93 246 95 51" … Qidiruvga "93 246" yoki "932469551"
--    yozilsa, boʻsh joylar tufayli topilmay qolardi.
--
--  YECHIM
--    v_yotqizishlar ga "telefon_raqam" ustuni qoʻshiladi —
--    faqat raqamlar (bemorlar.telefon_raqam, u allaqachon bor).
--    Dastur raqam yozilganda shu ustundan qidiradi.
--    Koʻrinishning qolgan qismi oʻzgarmaydi, yangi ustun
--    ENG OXIRIGA qoʻshiladi.
-- ============================================================

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                  WHERE n.nspname = 'public' AND p.proname = 'tezlik_ornatildi') THEN
    RAISE EXCEPTION 'Avval 38_tezlik.sql faylini ishga tushiring — bu fayl undan KEYIN ketadi.';
  END IF;
END $$;

DO $$
DECLARE d text; poz int; yangi text;
BEGIN
  d := pg_get_viewdef('public.v_yotqizishlar'::regclass, true);
  IF d ~ 'telefon_raqam' THEN
    RAISE NOTICE 'v_yotqizishlar — telefon_raqam allaqachon bor';
    RETURN;
  END IF;
  poz := position(E'\n   FROM ' in d);          -- asosiy FROM (ichki soʻrovlar chuqurroq surilgan)
  IF poz = 0 THEN
    RAISE EXCEPTION 'v_yotqizishlar taʼrifi kutilganidek emas — oʻzgartirilmadi.';
  END IF;
  yangi := substr(d, 1, poz - 1) || E',\n    b.telefon_raqam' || substr(d, poz);
  EXECUTE 'CREATE OR REPLACE VIEW public.v_yotqizishlar WITH (security_invoker = on) AS '
          || rtrim(yangi, E'; \n');
  RAISE NOTICE 'v_yotqizishlar — telefon_raqam qoʻshildi';
END $$;

CREATE OR REPLACE FUNCTION telefon_qidiruv_ornatildi() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon';
    EXECUTE 'REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon';
  END IF;
END $$;

-- TEKSHIRUV
SELECT
  CASE WHEN EXISTS (SELECT 1 FROM information_schema.columns
                     WHERE table_schema = 'public' AND table_name = 'v_yotqizishlar'
                       AND column_name = 'telefon_raqam')
       THEN 'toʻgʻri' ELSE 'XATO' END                                AS "telefon_raqam ustuni",
  CASE WHEN position('hsb.umumiy' in pg_get_viewdef('public.v_yotqizishlar'::regclass)) > 0
       THEN 'toʻgʻri' ELSE 'XATO' END                                AS "38 dagi tezlik saqlangan",
  CASE WHEN NOT EXISTS (SELECT 1 FROM v_yotqizishlar v JOIN bemorlar b ON b.id = v.bemor_id
                         WHERE v.telefon_raqam IS DISTINCT FROM b.telefon_raqam)
       THEN 'toʻgʻri' ELSE 'XATO' END                                AS "raqamlar mos";
