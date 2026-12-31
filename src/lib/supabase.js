import { createClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL
const key = import.meta.env.VITE_SUPABASE_ANON_KEY

export const sozlanmagan = !url || !key || url.includes('xxxxxxxx')

export const supabase = sozlanmagan
  ? null
  : createClient(url, key, {
      auth: { persistSession: true, autoRefreshToken: true }
    })

/* ============================================================
   Bazadagi xatolarni foydalanuvchi tiliga o'giramiz.
   Postgres trigger'lari o'zbekcha matn qaytaradi, shuning uchun
   ko'p hollarda xabarni to'g'ridan-to'g'ri ko'rsatamiz.
   ============================================================ */
export function xatoMatni(e) {
  if (!e) return 'Nomaʼlum xato.'
  const m = e.message || String(e)

  if (m.includes('koyka_band_emas'))
    return 'Bu koyka tanlangan sanalarda allaqachon band.'
  if (m.includes('bemorlar_telefon_uniq'))
    return 'Bu telefon raqami bilan bemor allaqachon roʻyxatda bor.'
  if (m.includes('insufficient_privilege') || m.includes('huquqi yoʻq'))
    return m.replace(/^.*?:\s*/, '')
  if (m.includes('Failed to fetch') || m.includes('NetworkError'))
    return 'Serverga ulanib boʻlmadi. Internetni tekshiring.'
  if (m.includes('Invalid login credentials'))
    return 'Telefon raqami yoki parol notoʻgʻri.'
  if (m.includes('Email not confirmed'))
    return 'Hisob tasdiqlanmagan. Supabase → Authentication → Providers → Email da '
         + '“Confirm email” ni oʻchiring.'

  /* xodim profili ochishdagi xatolar */
  if (m.includes('xodim_telefon_uniq'))
    return 'Bu telefon raqami bilan xodim allaqachon bor.'
  if (m.includes('User already registered') || m.includes('already been registered'))
    return 'Bu raqam bilan hisob allaqachon ochilgan. Boshqa raqam kiriting yoki '
         + 'mavjud profilni tahrirlang.'
  if (m.includes('Password should be at least'))
    return 'Parol juda qisqa — kamida 6 ta belgi boʻlsin.'
  if (m.includes('Signups not allowed') || m.includes('signup_disabled'))
    return 'Supabase’da yangi hisob ochish oʻchirilgan. Authentication → Providers → '
         + 'Email da “Allow new users to sign up” ni yoqing.'
  if (/is invalid/i.test(m) && /email|address/i.test(m))
    return 'Supabase bu login manzilini qabul qilmadi: ' + (m.match(/"([^"]+)"/) || [])[1]
         + '. Sabab — domen. Loyiha papkasidagi .env faylida '
         + 'VITE_LOGIN_DOMEN ni haqiqiy domenga oʻzgartiring '
         + '(masalan muhiddintabib.uz) va serverni qayta ishga tushiring. '
         + 'DIQQAT: domen bir marta tanlanadi — keyin oʻzgartirilsa, '
         + 'eski xodimlar tizimga kira olmay qoladi.'
  /* Baza yangilanmagan bo'lsa — qaysi faylni ishga tushirish kerakligini aytamiz */
  if (/Could not find the function/i.test(m) || m.includes('PGRST202')) {
    if (/chegirma_/.test(m))
      return 'Bu imkoniyat bazada hali yoʻq. Supabase → SQL Editor da '
           + '46_bepul_va_chegirma.sql faylini ishga tushiring.'
    if (/minus_kun/.test(m))
      return 'Bu imkoniyat bazada hali yoʻq. Supabase → SQL Editor da '
           + '45_minus_puli_va_qayta_qabul.sql faylini ishga tushiring.'
    if (/p_hisob/.test(m))
      return 'Bu imkoniyat bazada hali yoʻq. Supabase → SQL Editor da '
           + '44_qaytarish_va_sana.sql faylini ishga tushiring.'
    if (/tolov_qaytar|qaytariladi|ortiqcha_hisobga/.test(m))
      return 'Pul qaytarish funksiyasi bazada hali yoʻq. Supabase → SQL Editor da '
           + '24_qaytarish.sql faylini ishga tushiring.'
    if (/xodim_yashir|yashirin_bormi/.test(m))
      return 'Bu imkoniyat bazada hali yoʻq. Supabase → SQL Editor da '
           + '25_yashirin_admin.sql faylini ishga tushiring.'
    if (/kursni_davom|dam_rejala|rejadagi_damlar|chiqish_tuzat|chiqish_hisobi|bemor_taklif|p_bepul/.test(m))
      return 'Bu imkoniyat bazada hali yoʻq. Supabase → SQL Editor da '
           + '42_mijoz_talablari_2.sql faylini ishga tushiring.'
    if (/bemor_tahrir|tugilgan_yil_yoz|tolov_usul_tuzat|dam_kun_/.test(m))
      return 'Bu imkoniyat bazada hali yoʻq. Supabase → SQL Editor da '
           + '40_mijoz_talablari.sql faylini ishga tushiring.'
    if (/bemor_ochir|xona_tahrir|xona_koyka/.test(m))
      return 'Oʻchirish va tahrirlash funksiyalari bazada hali yoʻq. Supabase → SQL '
           + 'Editor da 26_tahrir_ochirish.sql faylini ishga tushiring.'
    return 'Bu amal bazada hali oʻrnatilmagan. SQL fayllarini tartib bilan ishga '
         + 'tushiring (07_tekshirish.sql qaysi fayl kerakligini koʻrsatadi).'
  }
  if (m.includes('For security purposes') || m.includes('rate limit')
      || m.includes('Too many requests'))
    return 'Juda tez-tez soʻralmoqda. Bir necha daqiqadan soʻng qayta urinib koʻring.'
  return m
}

/* ============================================================
   MA'LUMOT O'QISH — barchasi VIEW lardan
   ============================================================ */
export const db = {
  umumiy: () =>
    supabase.from('v_umumiy').select('*').single(),

  yotganlar: () =>
    supabase.from('v_hozir_yotganlar').select('*').order('xona'),

  /* f.hajm berilsa — faqat bitta sahifa (f.sahifa, 0 dan) va umumiy son
     (javobdagi count) qaytadi. Berilmasa — hammasi, avvalgidek. */
  yotqizishlar: async (f = {}) => {
    const r = await yotqizishlarSorov(f, true)
    /* 39_telefon_qidiruv.sql hali ishga tushmagan boʻlsa — eski usulda */
    if (r.error && /telefon_raqam/.test(r.error.message || '')) return yotqizishlarSorov(f, false)
    return r
  },

  qarzdorlar: () => supabase.from('v_qarzdorlar').select('*'),

  xonalar: () => supabase.from('v_xona_holati').select('*').order('raqam'),

  /* Har bir koyka bo'yicha bitta qator — Xonalar ekrani (12_xonalar_korinishi.sql) */
  koykaHolati: () => supabase.from('v_koykalar').select('*'),

  bolimlar: () => supabase.from('bolimlar').select('*').order('tartib'),
  bolimNarxlari: () => supabase.from('bolim_narxlari').select('*'),

  koykalar: () =>
    supabase.from('koykalar').select('id, raqam, xona_id, xonalar(raqam, bolim_id, tamirlashda)'),

  /* Bronlar — holat ekranda hisoblangan holda keladi (14_bronlar.sql) */
  bronlar: (f = {}) => {
    let q = supabase.from('v_bronlar').select('*')
    if (f.holat) q = q.eq('holat', f.holat)
    return q.order('kirish')
  },

  /* Tanlangan sanalarda qaysi xonada joy bor (14_bronlar.sql) */
  bronBoshJoylar: (kirish, chiqish, jins = null, bron = null) =>
    supabase.rpc('bron_bosh_joylar', {
      p_kirish: kirish,
      p_chiqish: chiqish,
      ...(jins ? { p_jins: jins } : {}),
      ...(bron ? { p_bron: bron } : {})
    }),

  bronKonfliktlari: () => supabase.from('v_bron_konfliktlari').select('*'),

  tolovlar: (f = {}) => {
    let q = supabase.from('v_tolovlar').select('*')
    if (f.yotqizish_id) q = q.eq('yotqizish_id', f.yotqizish_id)
    if (f.dan) q = q.gte('sana', f.dan)
    if (f.gacha) q = q.lte('sana', f.gacha)
    if (f.usuli) q = q.eq('usuli', f.usuli)
    return q.order('tolov_id', { ascending: false })
  },

  tariflar: () => supabase.from('tariflar').select('*'),

  damKunlari: (yotqizishId) =>
    supabase.from('dam_kunlari').select('*')
      .eq('yotqizish_id', yotqizishId).is('bekor_vaqt', null).order('sana'),

  /* 45: ayrilgan kunlar — hozir qancha qaytariladi va qaytarilgani */
  minusKunlar: (yotqizishId) =>
    supabase.rpc('minus_kunlar', { p_yotqizish: yotqizishId }),

  /* "Tizimdan chiqarilmagan": rejadagi muddati tugagan, lekin hali yotgan
     deb turganlar. Pul ustunlari ataylab soʻralmaydi — registrator ham koʻradi. */
  chiqarilmaganlar: (bugun) =>
    supabase.from('v_yotqizishlar')
      .select('yotqizish_id, fish, telefon, roli, xona, koyka, xonada, reja_chiqish')
      .eq('holat', 'yotmoqda').lt('reja_chiqish', bugun).order('reja_chiqish'),

  bolimHisoboti: () => supabase.from('v_bolim_hisoboti').select('*'),

  /* Muddati o'tgan, chiqarilmagan bemorlar (06_tuzatishlar.sql) */
  tasdiqlanmagan: () =>
    supabase.from('v_tasdiqlanmagan').select('*').order('kechikkan_kun', { ascending: false }),

  /* Ovqat hisobi — mahal bo'yicha (06_tuzatishlar.sql) */
  ovqatHisobi: (sana = null) =>
    supabase.rpc('ovqat_hisobi', sana ? { p_sana: sana } : {}),

  /* Mavjud bemorni telefon yoki ism bo'yicha topish — dublikatni oldini olish */
  /* 42: ism yoki telefon boʻyicha avval kelgan bemorlar — manzili,
     tugʻilgan yili bilan ("Yangi bemor" formasi toʻldirishi uchun) */
  bemorTaklif: (matn) => supabase.rpc('bemor_taklif', { p_matn: matn }),

  /* Eski bemor tanlanganda: oxirgi tashrifidagi tashxis va sanasi */
  oxirgiTashxis: (bemorId) =>
    supabase.from('yotqizishlar').select('tashxis, kirish_sana')
      .eq('bemor_id', bemorId).neq('holat', 'bekor')
      .not('tashxis', 'is', null).neq('tashxis', '')
      .order('kirish_sana', { ascending: false }).order('id', { ascending: false })
      .limit(1).maybeSingle(),

  /* 42: ketgan sana tuzatishlari tarixi va oldindan hisob */
  chiqishTarixi: (yotqizishId) =>
    supabase.from('chiqish_tuzatish').select('*')
      .eq('yotqizish_id', yotqizishId).order('vaqt', { ascending: false }),
  chiqishHisobi: (yotqizishId, vaqt) =>
    supabase.rpc('chiqish_hisobi', { p_yotqizish: yotqizishId, p_vaqt: vaqt }),

  bemorQidir: (matn) => supabase.rpc('bemor_qidir', { p_matn: matn }),

  /* Shu raqamga ochiq bron bormi (19_bron_bogla.sql) —
     "Yangi bemor" formasi ogohlantirish uchun chaqiradi */
  bronQidir: (telefon) => supabase.rpc('bron_qidir', { p_telefon: telefon }),

  /* Bemorga biriktirilgan farzand va qarovchilar (08_hamrohlar.sql) */
  hamrohlar: (yotqizishId) => supabase.rpc('hamrohlar', { p_yotqizish: yotqizishId }),

  /* Sozlamalar — xona turlari va narxlari (11_xona_turlari.sql) */
  xonaNarxlari: () => supabase.from('v_xona_narxlari').select('*'),

  /* Xodim profillari (17_xodimlar.sql) */
  xodimlar: () => supabase.from('v_xodimlar').select('*'),

  narxTarixi: (limit = 30) =>
    supabase.from('narx_tarixi').select('*').order('vaqt', { ascending: false }).limit(limit),

  hisobotKunlik: (dan, gacha) =>
    supabase.rpc('hisobot_kunlik', { p_dan: dan, p_gacha: gacha }),

  hisobotMoliya: (dan, gacha) =>
    supabase.rpc('hisobot_moliya', { p_dan: dan, p_gacha: gacha }),

  hisobotKassir: (dan, gacha) =>
    supabase.rpc('hisobot_kassir', { p_dan: dan, p_gacha: gacha }),

  /* ---- 15_hisobotlar.sql ---- */
  hisobotXulosa: (dan, gacha) =>
    supabase.rpc('hisobot_xulosa', { p_dan: dan, p_gacha: gacha }),

  hisobotBemorlar: (dan, gacha) =>
    supabase.rpc('hisobot_bemorlar', { p_dan: dan, p_gacha: gacha }),

  /* Ovqat hisobi — haqiqiy chiqish sanasi bo'yicha */
  hisobotOvqat: (dan, gacha) =>
    supabase.rpc('hisobot_ovqat', { p_dan: dan, p_gacha: gacha }),

  hisobotBron: (dan, gacha) =>
    supabase.rpc('hisobot_bron', { p_dan: dan, p_gacha: gacha }),

  boshXonalar: (sana, bolim = null) =>
    supabase.rpc('bosh_xonalar', { p_sana: sana, p_bolim: bolim }),

  chek: (tolovId) => supabase.rpc('chek', { p_tolov: tolovId })
}

/* ============================================================
   AMALLAR — hammasi RPC orqali.
   Huquq tekshiruvi baza ichida, bu yerda emas.
   ============================================================ */
export const amal = {
  /* Bemor + farzand/qarovchilari — bitta tranzaksiyada (08_hamrohlar.sql).
     Hamrohlar avtomatik asosiy bemorga biriktiriladi. */
  bemorQabul: (p) =>
    supabase.rpc('bemor_qabul', {
      p_familiya: p.familiya,
      p_ism: p.ism,
      p_jins: p.jins,
      p_telefon: p.telefon,
      p_yosh: p.yosh,
      p_chet_el: p.chet_el,
      p_koyka: p.koyka_id ?? null,
      p_kirish: p.kirish,
      p_reja_chiqish: p.reja_chiqish,
      p_oldindan: p.oldindan ?? 0,
      p_bemor_id: p.bemor_id ?? null,
      p_hamrohlar: p.hamrohlar ?? []
    }),

  /* Otasining ismi, tugʻilgan sana, manzil — 27_bemor_malumotlari.sql.
     bemor_qabul() imzosiga tegmaslik uchun ro'yxatga olingandan
     KEYIN, alohida chaqiriladi (tashxisYoz bilan bir xil qolipda). */
  bemorMalumot: (yotqizishId, p) =>
    supabase.rpc('bemor_malumot_yoz', {
      p_yotqizish: yotqizishId,
      p_otasining_ismi: p.otasining_ismi || null,
      p_tugilgan_sana: p.tugilgan_sana || null,
      p_viloyat: p.viloyat || null,
      p_tuman: p.tuman || null,
      p_mahalla: p.mahalla || null,
      p_kocha: p.kocha || null,
      p_uy_raqami: p.uy_raqami || null,
      p_kvartira: p.kvartira || null,
      p_fuqaroligi: p.fuqaroligi || null
    }),

  /* ---- 40_mijoz_talablari.sql ----
     Formadagi hamma maydon aynan yoziladi (boʻshatilgani boʻshaydi) */
  bemorTahrir: (yotqizishId, p) =>
    supabase.rpc('bemor_tahrir', {
      p_yotqizish: yotqizishId,
      p_familiya: p.familiya,
      p_ism: p.ism,
      p_otasining_ismi: p.otasining_ismi || null,
      p_tugilgan_sana: p.tugilgan_sana || null,
      p_tugilgan_yil: p.tugilgan_yil ? Number(p.tugilgan_yil) : null,
      p_viloyat: p.viloyat || null,
      p_tuman: p.tuman || null,
      p_mahalla: p.mahalla || null,
      p_kocha: p.kocha || null,
      p_uy_raqami: p.uy_raqami || null,
      p_kvartira: p.kvartira || null,
      p_fuqaroligi: p.fuqaroligi || null
    }),

  tugilganYil: (yotqizishId, yil) =>
    supabase.rpc('tugilgan_yil_yoz', { p_yotqizish: yotqizishId, p_yil: yil }),

  tolovUsulTuzat: (tolovId, usuli) =>
    supabase.rpc('tolov_usul_tuzat', { p_tolov: tolovId, p_usuli: usuli }),

  /* Oʻtib ketgan kunni dam olish kuni deb belgilash / belgini olish */
  damKunBelgila: (yotqizishId, sana) =>
    supabase.rpc('dam_kun_belgila', { p_yotqizish: yotqizishId, p_sana: sana }),
  /* 42: kun hisobdan butunlay ayiriladi — pul olinmaydi, sabab shart */
  kunAyir: (yotqizishId, sana, sabab) =>
    supabase.rpc('dam_kun_belgila',
      { p_yotqizish: yotqizishId, p_sana: sana, p_bepul: true, p_sabab: sabab }),
  /* 45: ayrilgan kun pulini qaytarish — bir kunga bir marta */
  minusKunQaytar: (id, usuli, summa) =>
    supabase.rpc('minus_kun_qaytar', { p_id: id, p_usuli: usuli, p_summa: summa }),
  /* 46: bepul davolash va chegirma — faqat Admin, sabab shart */
  chegirmaBer: (yotqizishId, turi, qiymat, sabab, hamrohlar) =>
    supabase.rpc('chegirma_ber', { p_yotqizish: yotqizishId, p_turi: turi,
      p_qiymat: qiymat, p_sabab: sabab, p_hamrohlar: !!hamrohlar }),
  chegirmaBekor: (yotqizishId, sabab) =>
    supabase.rpc('chegirma_bekor', { p_yotqizish: yotqizishId, p_sabab: sabab }),
  damKunBekor: (id) => supabase.rpc('dam_kun_bekor', { p_id: id }),

  bemorJoylashtir: (p) =>
    supabase.rpc('bemor_joylashtir', {
      p_familiya: p.familiya,
      p_ism: p.ism,
      p_jins: p.jins,
      p_telefon: p.telefon,
      p_yosh: p.yosh,
      p_chet_el: p.chet_el,
      p_roli: p.roli,
      p_koyka: p.koyka_id ?? null,
      p_kirish: p.kirish,
      p_reja_chiqish: p.reja_chiqish,
      p_oldindan: p.oldindan ?? 0,
      p_asosiy: p.asosiy ?? null,
      /* qayta kelgan bemor uchun — mavjud yozuv ishlatiladi, dublikat yaratilmaydi */
      p_bemor_id: p.bemor_id ?? null
    }),

  koykaBiriktir: (yotqizishId, koykaId) =>
    supabase.rpc('koyka_biriktir', { p_yotqizish: yotqizishId, p_koyka: koykaId }),

  bemorChiqar: (yotqizishId, vaqt) =>
    supabase.rpc('bemor_chiqar',
      vaqt ? { p_yotqizish: yotqizishId, p_vaqt: vaqt } : { p_yotqizish: yotqizishId }),


  /* 13_chek.sql: endi chek raqami va qolgan qarz qaytadi —
     to'lovdan keyin chekni darhol chiqarish uchun kerak */
  tolovQosh: (yotqizishId, summa, usuli, izoh = null) =>
    supabase.rpc('tolov_qosh', {
      p_yotqizish: yotqizishId, p_summa: summa, p_usuli: usuli,
      ...(izoh ? { p_izoh: izoh } : {})
    }),

  /* ---- 24_qaytarish.sql — ortiqcha to'lovni qaytarish ----
     Bemor erta ketsa hisob kamayadi, to'langan pul esa joyida
     qoladi. Farqi shu yerdan rasman qaytariladi: tolovlar
     jadvaliga manfiy qator tushadi, kassadagi pul kamayadi,
     tilxat chiqariladi. */
  tolovQaytar: (yotqizishId, summa, usuli, izoh = null) =>
    supabase.rpc('tolov_qaytar', {
      p_yotqizish: yotqizishId, p_summa: summa, p_usuli: usuli,
      ...(izoh ? { p_izoh: izoh } : {})
    }),

  /* Pul qaytarilmaydi — xizmat hisobiga o'tkaziladi (super admin).
     Chiqib ketgan bemor uchun. */
  ortiqchaHisobga: (yotqizishId, sabab) =>
    supabase.rpc('ortiqcha_hisobga', { p_yotqizish: yotqizishId, p_sabab: sabab }),

  muddatUzaytir: (yotqizishId, yangiSana) =>
    supabase.rpc('muddat_uzaytir', { p_yotqizish: yotqizishId, p_yangi: yangiSana }),

  /* ---- Bronlar (14_bronlar.sql) ---- */
  bronQosh: (p) =>
    supabase.rpc('bron_qosh', {
      p_ismi: p.ismi, p_telefon: p.telefon, p_jins: p.jins,
      p_kirish: p.kirish, p_chiqish: p.chiqish,
      p_kishi: p.kishi ?? 1,
      p_bolim_id: p.bolim_id ?? null,
      p_xona_id: p.xona_id ?? null,
      p_izoh: p.izoh || null
    }),

  /* Bron xonasini almashtirish (20_bron_xona.sql).
     xonaId = null -> bron xonasiz qoladi. */
  bronXona: (bronId, xonaId = null) =>
    supabase.rpc('bron_xona', { p_bron: bronId, p_xona_id: xonaId }),

  bronHolat: (bronId, holat, sabab = null) =>
    supabase.rpc('bron_holat', { p_bron: bronId, p_holat: holat, p_sabab: sabab }),

  /* Bemor ro'yxatga olingandan KEYIN chaqiriladi */
  bronQabulBelgila: (bronId, yotqizishId) =>
    supabase.rpc('bron_qabul_belgila', { p_bron: bronId, p_yotqizish: yotqizishId }),

  /* ---- Tashxis (16_tashxis.sql) ----
     Alohida funksiya: bemor_qabul() va bron_qosh() imzosini
     o'zgartirmaslik uchun. Tahrirlash uchun ham shu ishlatiladi. */
  tashxisYoz: (yotqizishId, tashxis) =>
    supabase.rpc('tashxis_yoz', { p_yotqizish: yotqizishId, p_tashxis: tashxis }),

  bronTashxis: (bronId, tashxis) =>
    supabase.rpc('bron_tashxis', { p_bron: bronId, p_tashxis: tashxis }),

  qarovchiniBemorga: (yotqizishId) =>
    supabase.rpc('qarovchini_bemorga', { p_yotqizish: yotqizishId }),

  /* Bemor -> Qarovchi, teskarisi (28_dam_olish.sql) */
  bemorniQarovchiga: (yotqizishId) =>
    supabase.rpc('bemorni_qarovchiga', { p_yotqizish: yotqizishId }),

  /* Davolanish <-> Dam olish holatini almashtirish
     (28_dam_olish.sql, sanalar — 33_dam_muddati_va_kurs.sql).
       sana   — yangi bosqich qaysi kundan boshlanadi (boʻsh = bugun)
       tugash — dam olish rejadagi tugash sanasi
       reja   — yangi kursning rejadagi chiqish sanasi
     Berilmagan maydon umuman yuborilmaydi — bazadagi DEFAULT ishlaydi. */
  holatOzgartir: (yotqizishId, yangiHolat, opt = {}) =>
    supabase.rpc('holat_ozgartir', {
      p_yotqizish: yotqizishId,
      p_yangi_holat: yangiHolat,
      ...(opt.sana   ? { p_sana: opt.sana }     : {}),
      ...(opt.tugash ? { p_tugash: opt.tugash } : {}),
      ...(opt.reja   ? { p_reja: opt.reja }     : {})
    }),

  /* Narxlar — super_admin va buxgalter (09_narx_va_telefon.sql).
     Har bir o'zgarish narx_tarixi ga yoziladi. */
  tarifOzgartir: (kalit, qiymat, izoh = null) =>
    supabase.rpc('tarif_ozgartir', izoh
      ? { p_kalit: kalit, p_qiymat: qiymat, p_izoh: izoh }
      : { p_kalit: kalit, p_qiymat: qiymat }),

  /* Xona narxi turga bog'langan (11_xona_turlari.sql) */
  xonaTuriNarx: (turi, narx) =>
    supabase.rpc('xona_turi_narx', { p_turi: turi, p_narx: narx }),

  /* Dam olish narxi (kunlik), turga bog'langan (28_dam_olish.sql) */
  xonaTuriDamNarx: (turi, narx) =>
    supabase.rpc('xona_turi_dam_narx', { p_turi: turi, p_narx: narx }),

  /* Qarovchi narxi, xona turiga bog'langan (32_qarovchi_xona_narxi.sql).
     0 = alohida narx yo'q, umumiy (tariflar.qarovchi) ishlatiladi. */
  xonaTuriQarovchiNarx: (turi, narx) =>
    supabase.rpc('xona_turi_qarovchi_narx', { p_turi: turi, p_narx: narx }),

  /* Bo'lim narxlari — bemor narxi bo'limga qarab (30_bolim_narxlari.sql) */
  bolimQosh: (nomi, jins) =>
    supabase.rpc('bolim_qosh', { p_nomi: nomi, p_jins: jins }),
  bolimTahrir: (bolimId, nomi, jins) =>
    supabase.rpc('bolim_tahrir', { p_bolim_id: bolimId, p_nomi: nomi, p_jins: jins }),
  bolimNarxOzgartir: (bolimId, kalit, narx) =>
    supabase.rpc('bolim_narx_ozgartir', { p_bolim_id: bolimId, p_kalit: kalit, p_narx: narx }),

  /* Xonalar ekrani (12_xonalar_korinishi.sql) */
  xonaQosh: (bolimId, raqam, turi, sigim) =>
    supabase.rpc('xona_qosh', { p_bolim_id: bolimId, p_raqam: raqam,
                                p_turi: turi, p_sigim: sigim }),

  xonaTamir: (xonaId, tamir) =>
    supabase.rpc('xona_tamir', { p_xona: xonaId, p_tamir: tamir }),

  /* ---------- XODIMLAR (17_xodimlar.sql) — faqat super_admin ---------- */
  xodimTelefonBand: (telefon) =>
    supabase.rpc('xodim_telefon_band', { p_telefon: telefon }),

  xodimQosh: (p) =>
    supabase.rpc('xodim_qosh', {
      p_auth_id: p.auth_id || null,
      p_familiya: p.familiya,
      p_ism: p.ism,
      p_telefon: p.telefon,
      p_rol: p.rol
    }),

  xodimTahrir: (p) =>
    supabase.rpc('xodim_tahrir', {
      p_id: p.id,
      p_familiya: p.familiya ?? null,
      p_ism: p.ism ?? null,
      p_rol: p.rol ?? null,
      p_faol: p.faol ?? null
    }),

  xodimBogla: (id, authId) =>
    supabase.rpc('xodim_bogla', { p_id: id, p_auth_id: authId }),

  /* ---------- login va parol (22_xodim_login.sql) ----------
     Parol Supabase Auth'da yotadi. Uni ilovadan o'zgartirish
     uchun maxfiy kalit kerak bo'lardi — o'rniga baza ichidagi
     SECURITY DEFINER funksiya ishlatiladi. */
  xodimParol: (id, parol) =>
    supabase.rpc('xodim_parol', { p_id: id, p_parol: parol }),

  /* ---- 26_tahrir_ochirish.sql ----
     Bemorni oʻchirish. Toʻlovi boʻlmasa yozuv butunlay ketadi;
     toʻlov qabul qilingan boʻlsa oʻchmaydi — "bekor" deb
     belgilanadi va sabab yoziladi (kassa hisoboti buzilmasin).
     Qaytadi: { amal: 'ochirildi' | 'bekor', xabar }. */
  /* Yozuvni toʻlovlari bilan BUTUNLAY oʻchirish — faqat admin
     (35_toliq_ochirish.sql). Oʻchirishdan oldin toʻliq nusxa
     "ochirilgan_yozuvlar" daftariga koʻchiriladi. */
  /* Bemor kelgan aniq vaqt — sutka shundan sanaladi (36_sutka_hisobi.sql).
     vaqt: '2026-09-20T19:00:00+05:00' koʻrinishida. */
  kirishVaqti: (yotqizishId, vaqt) =>
    supabase.rpc('kirish_vaqti_yoz', { p_yotqizish: yotqizishId, p_vaqt: vaqt }),

  /* 42: dam olishdan keyin TOʻXTAGAN kursni qolgan kunlari bilan
     davom ettirish — yangi kurs narxi yozilmaydi */
  kursniDavom: (yotqizishId, sana, reja) =>
    supabase.rpc('kursni_davom', { p_yotqizish: yotqizishId, p_sana: sana, p_reja: reja }),

  /* 42: dam olishni kelajakdagi kunga rejalash (sana = null — bekor) */
  damRejala: (yotqizishId, sana, tugash = null) =>
    supabase.rpc('dam_rejala', { p_yotqizish: yotqizishId, p_sana: sana, p_tugash: tugash }),

  /* 42: ketgan sanani tuzatish — faqat Admin, hisob qayta sanaladi.
     44: hisob — faqat baza avtomatik sanay olmagan sana uchun, qoʻlda */
  chiqishTuzat: (yotqizishId, vaqt, sabab, hisob = null) =>
    supabase.rpc('chiqish_tuzat', {
      p_yotqizish: yotqizishId, p_vaqt: vaqt, p_sabab: sabab,
      ...(hisob != null ? { p_hisob: hisob } : {})
    }),

  bemorButunlayOchir: (yotqizishId, sabab) =>
    supabase.rpc('bemor_butunlay_ochir', { p_yotqizish: yotqizishId, p_sabab: sabab }),

  bemorOchir: (yotqizishId, sabab = null) =>
    supabase.rpc('bemor_ochir', {
      p_yotqizish: yotqizishId,
      ...(sabab ? { p_sabab: sabab } : {})
    }),

  /* Xona raqami va boʻlimi. Bemor yotgan xonaning boʻlimi
     oʻzgarmaydi — buni baza tekshiradi. */
  xonaTahrir: (xonaId, raqam, bolimId) =>
    supabase.rpc('xona_tahrir', {
      p_xona: xonaId, p_raqam: raqam ?? null, p_bolim_id: bolimId ?? null
    }),

  /* Koyka soni. Yozuvlari bor koyka oʻchmaydi. */
  xonaKoyka: (xonaId, soni) =>
    supabase.rpc('xona_koyka', { p_xona: xonaId, p_soni: soni }),

  /* ---- 25_yashirin_admin.sql — roʻyxatda koʻrinmaydigan hisob ----
     Tizim egasining hisobi mijoz roʻyxatida turmasin. Bazada
     ham yopiq: RLS uni koʻrsatmaydi, trigger esa oʻzgartirishga
     yoʻl bermaydi. */
  xodimYashir: (id, yashirin = true) =>
    supabase.rpc('xodim_yashir', { p_id: id, p_yashirin: yashirin }),

  /* Yashirin hisob bormi — "ha/yoʻq". Kim ekani aytilmaydi. */
  yashirinBormi: () => supabase.rpc('yashirin_bormi'),

  /* Login manzilini ilova hisoblaydi — baza uni raqamga
     mosligini tekshiradi, shunda ikkalasi bir xil qoidada qoladi */
  xodimTelefon: (id, telefon) =>
    supabase.rpc('xodim_telefon', {
      p_id: id, p_telefon: telefon, p_login: loginEmail(telefon)
    }),

  /* O'z profili (23_mening_profilim.sql) — har qanday xodim.
     Kim ekani auth.uid() orqali aniqlanadi, bu yerdan
     yuborilmaydi. Rol o'zgarmaydi. */
  meningProfilim: (p) =>
    supabase.rpc('mening_profilim', {
      p_familiya: p.familiya,
      p_ism: p.ism,
      p_telefon: p.telefon,
      p_login: loginEmail(p.telefon)
    })
}

/* Rejadagi dam olishlar: kuni kelganlari dam olishga oʻtadi (42).
   Sahifa ochilganda chaqiriladi, 10 daqiqada koʻpi bilan bir marta.
   Xato boʻlsa jim turadi — roʻyxat yuklanishiga xalaqit bermasin. */
let damTekshirildi = 0
export async function damRejalariniQolla(rol) {
  if (!['super_admin', 'administrator', 'buxgalter'].includes(rol)) return 0
  if (Date.now() - damTekshirildi < 600000) return 0
  damTekshirildi = Date.now()
  const { data } = await supabase.rpc('rejadagi_damlar')
  return Number(data) || 0
}

/* ============================================================
   LOGIN = TELEFON RAQAM

   Supabase Auth email bilan ishlaydi, xodimlar esa telefon
   bilan kirishadi. Shuning uchun raqamdan o'zgarmas "soxta"
   pochta yasaymiz: 998901112233 -> 998901112233@tabib.local
   Bu pochtaga hech qachon xat yuborilmaydi — u shunchaki
   ichki identifikator. Eski (haqiqiy pochtali) hisoblar
   ishlayveradi: kiritilgan matnda "@" bo'lsa, u o'zgarishsiz
   ketadi.
   ============================================================ */
/* DIQQAT: bu domen BIR MARTA tanlanadi va keyin hech qachon
   o'zgarmaydi — xodimning logini shundan yasaladi. O'zgartirilsa,
   allaqachon ochilgan hisoblar topilmay qoladi.

   ".local", ".test", ".invalid" kabi domenlar Supabase tomonidan
   rad etiladi ("Email address ... is invalid"), shuning uchun
   haqiqiy domen ishlatiladi. Bu manzilga hech qachon xat
   yuborilmaydi — u faqat ichki identifikator. */
export const LOGIN_DOMEN =
  import.meta.env.VITE_LOGIN_DOMEN || 'muhiddintabib.uz'

export const raqamlar = (s) => String(s || '').replace(/\D/g, '')

export function loginEmail(kiritilgan) {
  const s = String(kiritilgan || '').trim()
  if (s.includes('@')) return s
  const r = raqamlar(s)
  return r ? `${r}@${LOGIN_DOMEN}` : s
}

/* ------------------------------------------------------------
   AUTH'DA HISOB OCHISH

   supabase.auth.signUp() joriy sessiyani yangi foydalanuvchiga
   almashtirib yuboradi — ya'ni super admin o'zi tizimdan
   chiqib qolardi. Shuning uchun alohida, sessiyani
   saqlamaydigan mijoz ochamiz va ishimiz tugagach tashlab
   yuboramiz.
   ------------------------------------------------------------ */
/* ------------------------------------------------------------
   ESKI PAROLNI TEKSHIRISH

   Xodim parolini almashtirishdan oldin eskisini yozadi. Uni
   tekshirish uchun kirish urinib ko'riladi — lekin ALOHIDA,
   sessiyani saqlamaydigan mijoz orqali, aks holda joriy
   sessiya almashib ketardi.
   ------------------------------------------------------------ */
export async function parolTekshir(login, parol) {
  if (sozlanmagan) throw new Error('Supabase ulanmagan.')
  const vaqtinchalik = createClient(url, key, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
      storageKey: 'tabib-parol-tekshir'
    }
  })
  const { error } = await vaqtinchalik.auth.signInWithPassword({
    email: login, password: parol
  })
  if (!error) return true
  const m = error.message || ''
  if (/Invalid login credentials/i.test(m)) return false
  throw error          // tarmoq yoki boshqa xato — yuqoriga uzatamiz
}

export async function authHisobOch(email, parol) {
  if (sozlanmagan) throw new Error('Supabase ulanmagan.')
  const vaqtinchalik = createClient(url, key, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
      storageKey: 'tabib-vaqtinchalik'
    }
  })
  const { data, error } = await vaqtinchalik.auth.signUp({
    email, password: parol
  })
  if (error) throw error
  const id = data?.user?.id
  if (!id) throw new Error('Hisob ochildi, lekin id qaytmadi.')
  return id
}

/* ============================================================
   Bemorlar roʻyxati soʻrovi.
   Qidiruv: ism-familiya, otasining ismi yoki telefon.
   Raqam yozilsa (masalan "93 246" yoki "932469551") — faqat
   raqamlar solishtiriladi, boʻsh joy va "+998" farq qilmaydi
   (39_telefon_qidiruv.sql dagi telefon_raqam ustuni orqali).
   ============================================================ */
export function qidiruvRaqami(matn) {
  const t = String(matn || '').trim()
  if (!/^[\d\s+()-]+$/.test(t)) return null
  let r = t.replace(/\D/g, '')
  if (r.length > 9 && r.startsWith('998')) r = r.slice(3)
  return r.length >= 2 ? r : null
}

/* Yotgan kun: yarim kunlik hisobdagi bemorda 6,5 boʻlishi mumkin
   (41_yarim_kun.sql). Fayl hali ishga tushmagan boʻlsa — eski sutka. */
export const kunMatn = (y) => String(Number(y.hisob_kun ?? y.yotgan_kun) || 0).replace('.', ',')

/* Qidiruvga sana yozilsa ("28", "28-kun", "28.09", "28.09.2026",
   "28-sentabr") — shu kuni KELGAN bemorlar koʻrsatiladi. Yil yoki oy
   yozilmasa bugungacha boʻlgan eng yaqin shunday kun olinadi. */
const OYLAR = ['yan', 'fev', 'mar', 'apr', 'may', 'iyun', 'iyul', 'avg', 'sen', 'okt', 'noy', 'dek']
export function qidiruvSanasi(matn, hozir = new Date()) {
  const t = String(matn || '').trim().toLowerCase()
  let kun, oy = null, yil = null, m
  if ((m = t.match(/^(\d{1,2})(?:[-\s]*(?:kun|kuni|chi|sana))?$/))) kun = +m[1]
  else if ((m = t.match(/^(\d{1,2})[./-](\d{1,2})(?:[./-](\d{4}|\d{2}))?$/))) {
    kun = +m[1]; oy = +m[2]
    if (m[3]) yil = m[3].length === 2 ? 2000 + +m[3] : +m[3]
  } else if ((m = t.match(/^(\d{1,2})[-\s]*([a-zʻ'’]{3,})(?:\s+(\d{4}))?$/))) {
    oy = OYLAR.findIndex((o) => m[2].startsWith(o)) + 1
    if (!oy) return null
    kun = +m[1]; if (m[3]) yil = +m[3]
  } else return null
  if (kun < 1 || kun > 31 || (oy !== null && (oy < 1 || oy > 12))) return null

  const bugun = new Date(hozir.getFullYear(), hozir.getMonth(), hozir.getDate())
  const yasa = (y, o) => {
    const d = new Date(y, o - 1, kun)
    return d.getMonth() === o - 1 ? d : null       // 31-fevral kabi sana yoʻq
  }
  let d = null
  if (yil) d = yasa(yil, oy)
  else for (let i = 0; i < 60 && !d; i++) {
    const s = oy
      ? yasa(bugun.getFullYear() - i, oy)
      : (() => { const b = new Date(bugun.getFullYear(), bugun.getMonth() - i, 1)
                 return yasa(b.getFullYear(), b.getMonth() + 1) })()
    if (s && s <= bugun) d = s
  }
  if (!d) return null
  return [d.getFullYear(), String(d.getMonth() + 1).padStart(2, '0'),
    String(d.getDate()).padStart(2, '0')].join('-')
}

function yotqizishlarSorov(f, raqamUstun) {
  let q = supabase.from('v_yotqizishlar')
    .select('*', f.hajm ? { count: 'exact' } : undefined)
  if (f.holat) q = q.eq('holat', f.holat)
  if (f.xonada === false) q = q.eq('xonada', false)
  if (f.bolim_id) q = q.eq('bolim_id', f.bolim_id)
  if (f.roli) q = q.eq('roli', f.roli)
  if (f.jins) q = q.eq('jins', f.jins)
  if (f.qarzdor === true) q = q.eq('qarzdor', true)
  if (f.qarzdor === false) q = q.eq('qarzdor', false)
  if (f.dan) q = q.gte('kirish_sana', f.dan)
  if (f.gacha) q = q.lte('kirish_sana', f.gacha)
  if (f.q) {
    const raqam = qidiruvRaqami(f.q)
    if (raqam && raqamUstun) q = q.or(`telefon_raqam.ilike.%${raqam}%,telefon.ilike.%${f.q}%`)
    else if (raqam) q = q.ilike('telefon', `%${raqam}%`)
    else q = q.or(`fish.ilike.%${f.q}%,otasining_ismi.ilike.%${f.q}%,telefon.ilike.%${f.q}%`)
  }
  q = q.order('kirish_sana', { ascending: false })
  if (f.hajm) {
    const bosh = (f.sahifa || 0) * f.hajm
    q = q.order('yotqizish_id', { ascending: false }).range(bosh, bosh + f.hajm - 1)
  }
  return q
}
