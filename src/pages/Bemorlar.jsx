import { useEffect, useMemo, useState, useCallback, useRef } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { db, amal, xatoMatni, qidiruvRaqami, qidiruvSanasi, kunMatn, damRejalariniQolla } from '../lib/supabase'
import { useAuth } from '../lib/auth'
import { Kutish } from '../components/Kutish'
import { Sahifalash, SAHIFA_HAJMI } from '../components/Sahifalash'
import AmallarMenyu from '../components/AmallarMenyu'
import { ChegirmaForma, ChegirmaPill, ChegirmaSatr, chegirmali } from '../components/Chegirma'
import Modal, { Xabar } from '../components/Modal'
import { chopEt, kunVaqt } from '../lib/chop'
import { kartaHtml, kartaCss, TOMONLAR } from '../print/karta'
import { chekHtml, chekCss } from '../print/chek'
import { VILOYATLAR, SNG_DAVLATLAR } from '../lib/hududlar'

/* ---------- yordamchilar ---------- */
const son = (n) => (Number(n) || 0).toLocaleString('ru-RU').replace(/\u00A0/g, ' ')
const som = (n) => son(n) + ' soʻm'
const sana = (s) => (s ? new Date(s).toLocaleDateString('ru-RU') : '—')
const bugun = () => {
  const d = new Date()
  return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10)
}
const qoshKun = (s, n) => {
  const d = new Date(s + 'T00:00:00')
  d.setDate(d.getDate() + n)
  /* bugun() bilan bir xil: toISOString() har doim UTC beradi — Toshkent
     (UTC+5) kabi ijobiy zonada mahalliy yarim tunni to'g'ridan-to'g'ri
     shu bilan chaqirsak, bir kun ORQAGA (oldingi kun) qaytib qolardi.
     Shu farqni qoplab qo'yamiz, aks holda har bir sana +N kun o'rniga
     +(N-1) kun bo'lib chiqadi. */
  return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10)
}
/* Tugʻilgan sanadan yoshni hisoblaydi — forma yoshni oʻzi toʻldirishi
   uchun. Bazadagi bemor_yoshi() ham aynan shunday sanaydi (tugʻilgan
   kun kelmagan boʻlsa yosh bir kam), ikkalasi bir xil chiqsin. */
const yoshHisobla = (s) => {
  /* Mijoz talabi: yosh FAQAT YILGA qarab — joriy yil − tugʻilgan yil,
     oy va kunga qaralmaydi. Bazadagi bemor_yoshi() ham shunday
     (37_xona_imtiyoz_yosh.sql), ikkalasi bir xil chiqadi. */
  if (!s) return null
  const d = new Date(s + 'T00:00:00')
  if (isNaN(d)) return null
  const y = new Date().getFullYear() - d.getFullYear()
  return y >= 0 && y <= 120 ? y : null
}
/* Hozirgi soat "HH:MM" — "Kelgan vaqti" maydonining boshlangʻich qiymati */
const hozirSoat = () => {
  const d = new Date()
  return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0')
}
/* Kurs oxirigacha yotsa jami qancha boʻladi. Xona almashgan bemorda
   oldingi kunlar muzlagan (avvalgi_summa), yangi narx esa kursning
   faqat QOLGAN kunlariga ishlaydi. Bazadagi kurs_jami() bilan bir xil. */
const kursJami = (y, kursKun) => {
  if (y.holat === 'chiqdi') return Number(y.umumiy) || 0
  return chegirmali(y, kursToliq(y, kursKun))
}
/* Oʻsha summa, chegirmasiz */
const kursToliq = (y, kursKun) => {
  const joriy = (Number(y.bemor_summa) || 0) + (Number(y.xona_summa) || 0)
  const oldin = Number(y.kurs_oldin_kun) || 0
  const ulush = kursKun > 0 && oldin > 0 ? Math.max(0, kursKun - oldin) / kursKun : 1
  return (Number(y.avvalgi_summa) || 0) + Math.round(joriy * ulush)
}
/* Tugʻilgan yil toʻgʻri yozilganmi (toʻliq 4 raqam) */
const yilTogri = (s) => /^\d{4}$/.test(String(s)) && +s >= 1900 && +s <= new Date().getFullYear()
const faqatRaqam = (s) => String(s || '').replace(/\D/g, '')
/* PostgREST filtriga tushadigan belgilarni tozalaymiz */
const tozala = (s) => s.replace(/[(),*"\\]/g, ' ').trim()

/* ---- Tezlik uchun xotira (sahifa yopilsa ham saqlanadi) ----
   Sahifaga qaytganda oxirgi roʻyxat DARHOL koʻrsatiladi, yangisi
   esa fonda keladi. Maʼlumot oʻzgarsa (toʻlov, chiqarish …)
   roʻyxat baribir qayta soʻraladi — xotira faqat kutishni yashiradi. */
const KESH = new Map()          // filtr → { d, count }
const KESH_MAX = 40
let keshFaol = null             // barcha yotganlar (koyka bandligi uchun)
let keshRef = null              // boʻlimlar, koykalar, kurs kuni
function keshYoz(kalit, qiymat) {
  KESH.delete(kalit)
  KESH.set(kalit, qiymat)
  if (KESH.size > KESH_MAX) KESH.delete(KESH.keys().next().value)
}

/* Ekrandagi filtr → serverga ketadigan soʻrov */
function filtrQur(f) {
  const qSana = qidiruvSanasi(f.q)     // qidiruvga sana yozilgan
  const kun = qSana || f.sana || undefined
  return {
    holat: f.holat === 'xonasiz' ? 'yotmoqda' : f.holat || undefined,
    bolim_id: f.bolim_id || undefined,
    jins: f.jins || undefined,
    qarzdor: f.qarzdor === '' ? undefined : f.qarzdor === 'ha',
    q: f.q && !qSana ? tozala(f.q) : undefined,
    dan: kun,
    gacha: kun,
    xonada: f.holat === 'xonasiz' ? false : undefined,
    hajm: SAHIFA_HAJMI,
    sahifa: f.sahifa
  }
}

/* Qidiruv — serverdagi bilan bir xil qoida, lekin shu zahoti
   (javob kelguncha koʻrinib turgan roʻyxatni darrov suzib beradi) */
function mosmi(y, matn) {
  const t = matn.trim().toLowerCase()
  if (!t) return true
  const kun = qidiruvSanasi(t)
  if (kun) return y.kirish_sana === kun
  const raqam = qidiruvRaqami(t)
  const tel = String(y.telefon || '').replace(/\D/g, '')
  if (raqam) return tel.includes(raqam) || String(y.telefon || '').toLowerCase().includes(t)
  return `${y.fish || ''}`.toLowerCase().includes(t)
    || String(y.otasining_ismi || '').toLowerCase().includes(t)
    || String(y.telefon || '').toLowerCase().includes(t)
}

const HOLATLAR = [
  { k: 'yotmoqda', n: 'Yotmoqda' },
  { k: 'xonasiz', n: 'Xonasiz' },
  { k: 'chiqdi', n: 'Chiqqan' },
  { k: '', n: 'Hammasi' }
]
const ROL_NOM = { bemor: 'Bemor', farzand: 'Farzand', qarovchi: 'Qarovchi' }

/* ============================================================
   ASOSIY EKRAN
   ============================================================ */
export default function Bemorlar() {
  const { can, rol } = useAuth()
  const loc = useLocation()
  const nav = useNavigate()

  const [f, setFxom] = useState({ holat: 'yotmoqda', q: '', bolim_id: '', jins: '', qarzdor: '', sana: '', sahifa: 0 })
  /* Filtr oʻzgarsa — birinchi sahifaga qaytamiz. Hech narsa
     oʻzgarmagan boʻlsa, qayta yuklamaymiz. */
  const setF = useCallback((fn) => setFxom((x) => {
    const y = typeof fn === 'function' ? fn(x) : fn
    const ozgardi = Object.keys(y).some((k) => k !== 'sahifa' && y[k] !== x[k])
    if (!ozgardi) return x
    return { ...y, sahifa: 0 }
  }), [])
  const sahifaga = (i) => setFxom((x) => ({ ...x, sahifa: i }))
  const [jami, setJami] = useState(0)
  const [qidiruv, setQidiruv] = useState('')
  const [royxat, setRoyxat] = useState(null)
  const [faol, setFaol] = useState(() => keshFaol || [])   // barcha yotayotganlar — koyka bandligi uchun
  const [ref, setRef] = useState(() => keshRef || { bolimlar: [], koykalar: [], kursKun: 10 })
  const [yuklanmoqda, setYuklanmoqda] = useState(false)
  const soRef = useRef(0)                       // eng oxirgi soʻrov raqami
  const [xato, setXato] = useState('')
  const [modal, setModal] = useState(null)      // {tur, yozuv}
  const [xabar, setXabar] = useState('')

  const bildir = useCallback((m) => {
    setXabar(m)
    setTimeout(() => setXabar(''), 4000)
  }, [])

  /* qidiruvni kechiktirib yuboramiz */
  useEffect(() => {
    const t = setTimeout(() => setF((x) => ({ ...x, q: qidiruv })), 250)
    return () => clearTimeout(t)
  }, [qidiruv])

  /* ma'lumotnomalar — bir marta */
  useEffect(() => {
    let bekor = false
    ;(async () => {
      const [b, k, t] = await Promise.all([db.bolimlar(), db.koykalar(), db.tariflar()])
      if (bekor) return
      const kurs = (t.data || []).find((x) => x.kalit === 'kurs_kun')
      keshRef = {
        bolimlar: b.data || [],
        koykalar: k.data || [],
        kursKun: kurs ? Number(kurs.qiymat) : 10,
        /* 41_yarim_kun.sql oʻrnatilgan boʻlsa bor */
        muolajaSoat: (t.data || []).find((x) => x.kalit === 'muolaja_soat')?.qiymat ?? null
      }
      setRef(keshRef)
    })()
    return () => { bekor = true }
  }, [])

  /* Barcha yotganlar — koyka bandligi va ochiq kartani yangilash
     uchun. Filtr oʻzgarganda EMAS, faqat sahifa ochilganda va
     biror amaldan keyin soʻraladi. */
  const faolYukla = useCallback(async () => {
    const a = await db.yotqizishlar({ holat: 'yotmoqda' })
    const aData = a.error ? (keshFaol || []) : (a.data || [])
    if (!a.error) keshFaol = aData
    setFaol(aData)
    return aData
  }, [])

  /* ro'yxat — joriy sahifa */
  const yukla = useCallback(async ({ faolHam = false } = {}) => {
    const filtr = filtrQur(f)
    const kalit = JSON.stringify(filtr)
    const so = ++soRef.current
    /* xotirada bor boʻlsa — darhol koʻrsatamiz */
    const eski = KESH.get(kalit)
    if (eski) { setRoyxat(eski.d); setJami(eski.count) }
    setYuklanmoqda(true)
    const [r, aData] = await Promise.all([
      db.yotqizishlar(filtr),
      faolHam ? faolYukla() : Promise.resolve(null)
    ])
    const a = aData || faol
    if (so !== soRef.current) return { d: r.data || [], a }   // eskirgan javob
    setYuklanmoqda(false)
    if (r.error) {
      if (!eski) { setXato(xatoMatni(r.error)); setRoyxat([]) }
      else bildir(xatoMatni(r.error))
      return { d: [], a }
    }
    setXato('')
    const d = r.data || []
    /* bemor chiqarilib, oxirgi sahifa boʻshab qolsa — oldingisiga */
    if (d.length === 0 && f.sahifa > 0 && (r.count || 0) > 0) {
      sahifaga(Math.max(0, Math.ceil(r.count / SAHIFA_HAJMI) - 1))
      return { d, a }
    }
    const count = r.count ?? d.length
    keshYoz(kalit, { d, count })
    setJami(count)
    setRoyxat(d)
    return { d, a }
  }, [f]) // eslint-disable-line react-hooks/exhaustive-deps

  /* Yangilash tugmasi va har qanday amaldan keyin — xotira tozalanadi */
  const toliqYangila = useCallback(() => {
    KESH.clear()
    /* "Tizimdan chiqarilmagan" ogohlantirishi ham yangilansin (Layout) */
    window.dispatchEvent(new Event('tabib:yangilandi'))
    return yukla({ faolHam: true })
  }, [yukla])

  useEffect(() => { faolYukla() }, [faolYukla])
  useEffect(() => {
    damRejalariniQolla(rol).then((n) => { if (n) toliqYangila() })
  }, [rol]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { yukla() }, [yukla])

  /* Xonalar ekranidan kelgan buyruq: bemorni qidirish yoki
     tanlangan koykaga yangi bemor qabul qilish */
  useEffect(() => {
    const st = loc.state
    if (!st) return
    if (st.qidir) {
      setQidiruv(st.qidir)
      setF((x) => ({ ...x, holat: '' }))
    }
    /* "Tizimdan chiqarilmagan" roʻyxatidan — bemor kartasi ochiladi */
    if (st.och) {
      faolYukla().then((a) => {
        const y = a.find((x) => x.yotqizish_id === st.och)
        if (y) setModal({ tur: 'karta', yozuv: y })
      })
    }
    if (st.yangiKoyka) {
      setModal({ tur: 'yangi', koyka: st.yangiKoyka, jins: st.jins })
    }
    /* Bronlar ekranidan "Qabul qilish" bosilgan — forma bron
       ma'lumotlari bilan to'ldiriladi, saqlangach bron belgilanadi */
    if (st.bron) {
      setModal({ tur: 'yangi', bron: st.bron, jins: st.bron.jins })
    }
    nav(loc.pathname, { replace: true, state: null })
  }, [loc.state]) // eslint-disable-line react-hooks/exhaustive-deps

  /* band koykalar va xona jinslari */
  const { bandKoyka, xonaJins } = useMemo(() => {
    const band = new Set()
    const jins = {}
    faol.forEach((y) => {
      if (!y.xona_id || y.koyka == null) return
      band.add(y.xona_id + ':' + y.koyka)
      jins[y.xona_id] = y.jins
    })
    return { bandKoyka: band, xonaJins: jins }
  }, [faol])

  const bolimMap = useMemo(() => {
    const m = {}
    ref.bolimlar.forEach((b) => { m[b.id] = b })
    return m
  }, [ref.bolimlar])

  /* berilgan jins uchun bo'sh koykalar, xonalar bo'yicha guruhlangan */
  const boshJoylar = useCallback((jinsi) => {
    const guruh = new Map()
    ref.koykalar.forEach((k) => {
      const x = k.xonalar
      if (!x || x.tamirlashda) return
      if (bandKoyka.has(k.xona_id + ':' + k.raqam)) return
      const bo = bolimMap[x.bolim_id]
      if (!bo) return
      if (bo.jins !== 'aralash' && bo.jins !== jinsi) return
      if (bo.jins !== 'aralash') {
        const mavjud = xonaJins[k.xona_id]
        if (mavjud && mavjud !== jinsi) return
      }
      const kalit = k.xona_id
      if (!guruh.has(kalit)) {
        guruh.set(kalit, { xona_id: k.xona_id, xona: x.raqam, bolim: bo.nomi, koykalar: [] })
      }
      guruh.get(kalit).koykalar.push({ id: k.id, raqam: k.raqam })
    })
    return [...guruh.values()]
      .map((g) => ({ ...g, koykalar: g.koykalar.sort((a, b) => a.raqam - b.raqam) }))
      .sort((a, b) => String(a.xona).localeCompare(String(b.xona), 'uz', { numeric: true }))
  }, [ref.koykalar, bandKoyka, xonaJins, bolimMap])

  const yopVaYangila = (m) => { setModal(null); if (m) bildir(m); toliqYangila() }
  /* Modalni yopmasdan yangilash — toʻlov qabul qilinganda kerak:
     buxgalter chekni koʻrib turib yana chiqara olsin.
     MUHIM: faqat fon roʻyxatini emas, OCHIQ TURGAN modalning "y"
     obyektini ham yangilaymiz — aks holda toʻlov qabul qilingandan
     keyin ham kartada eski qarz koʻrinib, "Chiqarish" yopiq boʻlib
     qolaverardi (modal yopib-qayta ochilgandagina toʻgʻrilanardi). */
  const yangila = async (m) => {
    if (m) bildir(m)
    const { d, a } = await toliqYangila()
    setModal((cur) => {
      if (!cur || !cur.yozuv) return cur
      const yangi = a.find((x) => x.yotqizish_id === cur.yozuv.yotqizish_id)
        || d.find((x) => x.yotqizish_id === cur.yozuv.yotqizish_id)
      return yangi ? { ...cur, yozuv: yangi } : cur
    })
  }

  /* Yozilayotgan qidiruv hali serverga ketmagan boʻlsa ham,
     koʻrinib turgan roʻyxat shu zahoti suziladi */
  const korinadi = useMemo(() => {
    if (!royxat) return royxat
    if (qidiruv.trim() === (f.q || '').trim()) return royxat
    /* shu matn bilan avval qidirilgan boʻlsa — xotiradan */
    const eski = KESH.get(JSON.stringify(filtrQur({ ...f, q: qidiruv, sahifa: 0 })))
    if (eski) return eski.d
    return royxat.filter((y) => mosmi(y, qidiruv))
  }, [royxat, qidiruv, f.q])

  if (xato) return <div className="alert err"><span>▲</span><div>{xato}</div></div>

  return (
    <div className="stack">
      {/* ---------- asboblar paneli ---------- */}
      <div className="toolbar">
        <div className="qidir">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor"
            strokeWidth="2" strokeLinecap="round"><circle cx="11" cy="11" r="7" /><path d="m20 20-3.5-3.5" /></svg>
          <input
            value={qidiruv}
            onChange={(e) => setQidiruv(e.target.value)}
            placeholder="Ism, telefon yoki kelgan kuni: 28"
            type="search"
          />
        </div>
        <button type="button" className={`btn icon yangila-t${yuklanmoqda ? ' aylan' : ''}`}
          onClick={() => toliqYangila()} title="Yangilash" aria-label="Roʻyxatni yangilash">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor"
            strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
            <path d="M21 12a9 9 0 1 1-2.64-6.36" /><path d="M21 3v6h-6" />
          </svg>
        </button>
        <span className="sp" />
        {can('royxat') && (
          <button className="btn pri" onClick={() => setModal({ tur: 'yangi' })}>
            + Yangi bemor
          </button>
        )}
      </div>

      <div className="chips">
        {HOLATLAR.map((h) => (
          <button key={h.k} className={`chip${f.holat === h.k ? ' on' : ''}`}
            onClick={() => setF((x) => ({ ...x, holat: h.k }))}>{h.n}</button>
        ))}
        <span className="sp" />
        <select className="mini" value={f.bolim_id}
          onChange={(e) => setF((x) => ({ ...x, bolim_id: e.target.value }))}>
          <option value="">Barcha boʻlimlar</option>
          {ref.bolimlar.map((b) => <option key={b.id} value={b.id}>{b.nomi}</option>)}
        </select>
        <select className="mini" value={f.jins}
          onChange={(e) => setF((x) => ({ ...x, jins: e.target.value }))}>
          <option value="">Jinsi</option>
          <option value="erkak">Erkak</option>
          <option value="ayol">Ayol</option>
        </select>
        <span className="sana-filtr" title="Kelgan sanasi boʻyicha">
          <span className="sana-filtr-l">Kelgan</span>
          <input type="date" className="mini" value={f.sana} max={bugun()}
            onChange={(e) => setF((x) => ({ ...x, sana: e.target.value }))} />
          {f.sana && (
            <button type="button" className="sana-filtr-x" aria-label="Sanani tozalash"
              onClick={() => setF((x) => ({ ...x, sana: '' }))}>×</button>
          )}
        </span>
        {can('pul') && (
          <select className="mini" value={f.qarzdor}
            onChange={(e) => setF((x) => ({ ...x, qarzdor: e.target.value }))}>
            <option value="">Qarzi</option>
            <option value="ha">Qarzdor</option>
            <option value="yoq">Qarzsiz</option>
          </select>
        )}
      </div>

      {qidiruvSanasi(qidiruv) && (
        <div className="hint"><b>{sana(qidiruvSanasi(qidiruv))}</b> kuni kelgan bemorlar.</div>
      )}

      {/* ---------- ro'yxat ---------- */}
      {!korinadi ? <Kutish /> : korinadi.length === 0 ? (
        <div className="todo">
          {yuklanmoqda ? 'Qidirilmoqda…' : 'Bu filtr boʻyicha bemor topilmadi.'}
          {(f.sana || qidiruvSanasi(f.q)) && f.holat !== '' && <> Chiqib ketganlarni ham koʻrish uchun „Hammasi“ni tanlang.</>}
        </div>
      ) : (
        <div className="card">
          <div className="scroll-x">
            <table className="clickable mobil-karta">
              <thead>
                <tr>
                  <th>Bemor</th>
                  <th>Xona</th>
                  <th>Kirish</th>
                  <th>Reja</th>
                  <th className="r">Kun</th>
                  {can('pul') && <th className="r">Qarz</th>}
                  <th>Holat</th>
                </tr>
              </thead>
              <tbody>
                {korinadi.map((y) => (
                  <tr key={y.yotqizish_id} onClick={() => setModal({ tur: 'karta', yozuv: y })}>
                    <td className="bosh">
                      <div className="nm">
                        {y.fish}{y.otasining_ismi && <> {y.otasining_ismi}</>}
                      </div>
                      <div className="sb">
                        <span className={`dot ${y.jins}`} />
                        {y.jins === 'erkak' ? 'Erkak' : 'Ayol'}
                        {y.roli !== 'bemor' && ` · ${ROL_NOM[y.roli]}`}
                        {y.telefon && ` · ${y.telefon}`}
                      </div>
                      {y.asosiy_fish && (
                        <div className="sb bog"><span className="ok-strelka">↳</span>{y.asosiy_fish} bilan</div>
                      )}
                      {y.hamroh_soni > 0 && (
                        <div className="sb bog">
                          <span className="ok-strelka">↳</span>{y.hamroh_soni} ta hamroh
                        </div>
                      )}
                    </td>
                    <td className="num" data-l="Xona / koyka">
                      {y.xonada ? `${y.xona} / ${y.koyka}` : <span className="muted">xonasiz</span>}
                    </td>
                    <td className="num" data-l="Kirgan">{sana(y.kirish_sana)}</td>
                    <td className="num" data-l="Reja boʻyicha">{sana(y.reja_chiqish)}</td>
                    <td className="r num" data-l="Kun">{kunMatn(y)}</td>
                    {can('pul') && (
                      <td className="r num" data-l="Qarz">
                        {Number(y.qarz) > 0
                          ? <b style={{ color: 'var(--full)' }}>{son(y.qarz)}</b>
                          : <span className="muted">—</span>}
                      </td>
                    )}
                    <td data-l="Holat"><HolatPill y={y} /> <ChegirmaPill y={y} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {korinadi && korinadi.length > 0 && korinadi === royxat && (
        <Sahifalash sahifa={f.sahifa} jami={jami} ozgar={sahifaga} />
      )}

      {/* ---------- modallar ---------- */}
      {modal?.tur === 'yangi' && (
        <YangiBemor
          ref_={ref} boshJoylar={boshJoylar} can={can}
          boshKoyka={modal.koyka} boshJins={modal.jins} bron={modal.bron}
          yop={() => setModal(null)} tugadi={yopVaYangila}
          ochBemor={(b) => { setModal(null); setQidiruv(b.telefon); setF((x) => ({ ...x, holat: '' })) }}
        />
      )}
      {modal?.tur === 'karta' && (
        <BemorKarta
          y={modal.yozuv} rol={rol} can={can} kursKun={ref.kursKun}
          ochish={(tur, extra) => setModal({ tur, yozuv: modal.yozuv, ...extra })}
          yop={() => setModal(null)} tugadi={yopVaYangila} yangila={yangila}
        />
      )}
      {modal?.tur === 'joylash' && (
        <Joylashtirish
          y={modal.yozuv} boshJoylar={boshJoylar}
          yop={() => setModal({ tur: 'karta', yozuv: modal.yozuv })} tugadi={yopVaYangila}
        />
      )}
      {modal?.tur === 'hamrohQosh' && (
        <HamrohQosh
          y={modal.yozuv} boshJoylar={boshJoylar} boshRoli={modal.roli}
          yop={() => setModal({ tur: 'karta', yozuv: modal.yozuv })} tugadi={yopVaYangila}
        />
      )}
      {modal?.tur === 'uzaytir' && (
        <Uzaytirish
          y={modal.yozuv} kursKun={ref.kursKun}
          yop={() => setModal({ tur: 'karta', yozuv: modal.yozuv })} tugadi={yopVaYangila}
        />
      )}
      {modal?.tur === 'malumotTahrir' && (
        <MalumotTahrir
          y={modal.yozuv}
          yop={() => setModal({ tur: 'karta', yozuv: modal.yozuv })} tugadi={yopVaYangila}
        />
      )}
      <Xabar matn={xabar} />
    </div>
  )
}

/* ---------- viloyat / tuman: roʻyxatdan yoki qoʻlda ----------
   Roʻyxatda yoʻq joy "Boshqa" orqali erkin yoziladi. Bazada
   turgan, lekin roʻyxatda yoʻq nom ham shu yerda koʻrinadi. */
const QOLDA = '__qolda'
/* Eski bemor tanlanganda toʻladigan maydonlar (tashxisdan tashqari) */
const SHAXS_MAYDON = ['familiya', 'ism', 'jins', 'telefon', 'yosh', 'chet_el', 'otasining_ismi',
  'tugilgan_sana', 'tugilgan_yil', 'davlat', 'viloyat', 'tuman', 'mahalla', 'kocha', 'uy_raqami', 'kvartira']
const UMUMIY_FUQAROLIK = ['Chet el fuqarosi', "O'zbekiston", 'Oʻzbekiston']

function TanlaYokiYoz({ id, label, royxat, qiymat, yoz, disabled, placeholder }) {
  const [qolda, setQolda] = useState(false)
  const begona = !!qiymat && !royxat.includes(qiymat) && !UMUMIY_FUQAROLIK.includes(qiymat)
  const erkin = !disabled && (qolda || begona)
  return (
    <div className="field">
      <label htmlFor={id}>{label}</label>
      <select id={id} disabled={disabled}
        value={erkin ? QOLDA : royxat.includes(qiymat) ? qiymat : ''}
        onChange={(e) => {
          const x = e.target.value
          setQolda(x === QOLDA)
          yoz(x === QOLDA ? '' : x)
        }}>
        <option value="">— tanlanmagan —</option>
        {royxat.map((n) => <option key={n} value={n}>{n}</option>)}
        <option value={QOLDA}>Boshqa (qoʻlda yozish)</option>
      </select>
      {erkin && (
        <input style={{ marginTop: 6 }} value={qiymat} aria-label={`${label} — qoʻlda`}
          onChange={(e) => { setQolda(true); yoz(e.target.value) }} placeholder={placeholder} />
      )}
    </div>
  )
}

function Hudud({ id, chet_el, davlat, viloyat, tuman, ozgar }) {
  /* Chet el: davlati roʻyxatdan, viloyat va tumani erkin yoziladi */
  if (chet_el) return (
    <>
      <TanlaYokiYoz key="d" id={`${id}-dav`} label="Fuqaroligi davlati" royxat={SNG_DAVLATLAR}
        qiymat={davlat} yoz={(x) => ozgar({ davlat: x })} placeholder="Davlat nomi" />
      <div className="field">
        <label htmlFor={`${id}-cvil`}>Viloyat</label>
        <input id={`${id}-cvil`} value={viloyat} placeholder="Viloyat nomi"
          onChange={(e) => ozgar({ viloyat: e.target.value })} />
      </div>
      <div className="field">
        <label htmlFor={`${id}-ctum`}>Tuman</label>
        <input id={`${id}-ctum`} value={tuman} placeholder="Tuman yoki shahar nomi"
          onChange={(e) => ozgar({ tuman: e.target.value })} />
      </div>
    </>
  )
  const tumanlar = (VILOYATLAR.find((r) => r.nomi === viloyat) || {}).tumanlar || []
  return (
    <>
      <TanlaYokiYoz key="v" id={`${id}-vil`} label="Viloyat"
        royxat={VILOYATLAR.map((r) => r.nomi)}
        qiymat={viloyat} yoz={(x) => ozgar({ viloyat: x, tuman: tumanlar.length ? '' : tuman })}
        placeholder="Viloyat nomi" />
      <TanlaYokiYoz key="t" id={`${id}-tum`} label="Tuman" royxat={tumanlar}
        qiymat={tuman} yoz={(x) => ozgar({ tuman: x })}
        disabled={!viloyat} placeholder="Tuman yoki shahar nomi" />
    </>
  )
}

/* Chek yoki tilxatni chop etadi. Xato boʻlsa matnini, boʻlmasa '' qaytaradi */
async function chekBos(tolovId) {
  const { data, error } = await db.chek(tolovId)
  if (error) return xatoMatni(error)
  const c = (data || [])[0]
  if (!c) return 'Chek maʼlumoti topilmadi.'
  chopEt({ html: chekHtml(c), css: chekCss, sarlavha: `Chek ${c.chek_raqam}` })
  return ''
}

/* ---------- holat belgisi ---------- */
function HolatPill({ y }) {
  if (y.holat === 'chiqdi') return <span className="pill neutral">Chiqdi</span>
  if (y.holat === 'bekor') return <span className="pill neutral">Bekor</span>
  const kechikkan = y.reja_chiqish < bugun()
  if (kechikkan) return <span className="pill full">Tizimdan chiqarilmagan</span>
  if (!y.xonada) return <span className="pill booked">Xonasiz</span>
  if (y.reja_chiqish === bugun()) return <span className="pill partial">Bugun chiqadi</span>
  return <span className="pill free">Yotmoqda</span>
}

/* ============================================================
   YANGI BEMOR
   ============================================================ */
function YangiBemor({ ref_, boshJoylar, can, yop, tugadi, ochBemor, boshKoyka, boshJins, bron }) {
  /* Bron ma'lumotlari — "Nazarov Bekzod" bitta maydonda kelgani uchun
     birinchi so'zni familiya, qolganini ism deb olamiz. */
  const bronBosh = useMemo(() => {
    if (!bron) return null
    const qism = String(bron.ismi || '').trim().split(/\s+/)
    return {
      familiya: qism[0] || '',
      ism: qism.slice(1).join(' ') || '',
      telefon: bron.telefon || '+998 ',
      jins: bron.jins || 'erkak',
      kirish: bron.kirish < bugun() ? bugun() : bron.kirish,
      reja_chiqish: bron.chiqish,
      tashxis: bron.tashxis || ''
    }
  }, [bron])

  const [v, setV] = useState({
    familiya: bronBosh?.familiya || '',
    ism: bronBosh?.ism || '',
    jins: bronBosh?.jins || boshJins || 'erkak',
    telefon: bronBosh?.telefon || '+998 ',
    yosh: '',
    chet_el: false,
    kirish: bronBosh?.kirish || bugun(),
    /* Kelgan soati — sutka shundan 24 soatdan sanaladi
       (36_sutka_hisobi.sql). Tegilmasa va sana bugun boʻlsa,
       baza aniq hozirgi soniyani oʻzi yozadi. */
    kirishSoat: hozirSoat(),
    soatOzgardi: false,
    reja_chiqish: bronBosh?.reja_chiqish || qoshKun(bugun(), ref_.kursKun),
    koyka_id: boshKoyka ? String(boshKoyka) : '', oldindan: '',
    tashxis: bronBosh?.tashxis || '',
    /* Qo'shimcha ma'lumotlar — 27_bemor_malumotlari.sql.
       Hammasi ixtiyoriy: bo'sh qoldirilsa kartada qo'lda
       to'ldirish uchun joy bo'sh qolaveradi. */
    otasining_ismi: '', tugilgan_sana: '', tugilgan_yil: '',
    davlat: '', viloyat: '', tuman: '', mahalla: '', kocha: '', uy_raqami: '', kvartira: ''
  })
  const [hamrohlar, setHamrohlar] = useState([])
  const [xato, setXato] = useState('')
  const [band, setBand] = useState(false)
  const [oxshash, setOxshash] = useState([])
  const [qayta, setQayta] = useState(null)   // mavjud bemorni qayta qabul qilish
  const [ochiqBron, setOchiqBron] = useState([])  // shu raqamga ochiq bron
  const [bronPisand, setBronPisand] = useState(false) // ogohlantirish yopildi
  const [bronXabar, setBronXabar] = useState('')  // bron qo'llanilgach izoh

  const set = (k, x) => setV((s) => ({ ...s, [k]: x }))

  /* ---- hamrohlar ---- */
  const hQosh = (roli) => setHamrohlar((s) => [...s, {
    kalit: Date.now() + Math.random(),
    roli, familiya: v.familiya, ism: '', jins: roli === 'qarovchi' ? 'ayol' : 'erkak',
    /* Fuqaroligi bemordan MUSTAQIL: chet ellik bemorning qarovchisi
       oʻzbekistonlik boʻlishi (va aksincha) mumkin. Boshida bemor
       bilan bir xil qilib qoʻyiladi, keyin oʻzgartiriladi. */
    yosh: '', chet_el: v.chet_el, koyka_id: ''
  }])
  const hOchir = (kalit) => setHamrohlar((s) => s.filter((h) => h.kalit !== kalit))
  const hSet = (kalit, k, x) =>
    setHamrohlar((s) => s.map((h) => (h.kalit === kalit ? { ...h, [k]: x } : h)))

  /* Shu formada allaqachon tanlangan koykalar boshqa qatorda chiqmasin */
  const joylarUchun = useCallback((jinsi, ozKoyka) => {
    const olingan = new Set(
      [v.koyka_id, ...hamrohlar.map((h) => h.koyka_id)].filter(Boolean).map(String)
    )
    if (ozKoyka) olingan.delete(String(ozKoyka))
    return boshJoylar(jinsi)
      .map((g) => ({ ...g, koykalar: g.koykalar.filter((k) => !olingan.has(String(k.id))) }))
      .filter((g) => g.koykalar.length > 0)
  }, [boshJoylar, v.koyka_id, hamrohlar])

  /* kurs muddati tarifdan kelib chiqadi.
     Bron bo'lsa — birinchi safar tegmaymiz, bronda kelishilgan
     sanalar saqlanadi. Keyin kirish o'zgartirilsa qayta hisoblanadi. */
  const [bronSana, setBronSana] = useState(!!bron)
  useEffect(() => {
    if (bronSana) { setBronSana(false); return }
    set('reja_chiqish', qoshKun(v.kirish, ref_.kursKun))
  }, [v.kirish, ref_.kursKun]) // eslint-disable-line react-hooks/exhaustive-deps

  /* Bronda xona band qilingan bo'lsa — o'sha xonadagi birinchi bo'sh koyka.
     Xona to'lib qolgan bo'lishi ham mumkin (bron kunidan keyin kelgan
     bo'lsa) — o'shanda administratorga aytiladi. */
  const [bronXonaBand, setBronXonaBand] = useState(false)
  useEffect(() => {
    if (!bron?.xona_id || v.koyka_id) return
    const g = boshJoylar(v.jins).find((x) => String(x.xona_id) === String(bron.xona_id))
    if (g && g.koykalar[0]) { set('koyka_id', String(g.koykalar[0].id)); setBronXonaBand(false) }
    else setBronXonaBand(true)
  }, [bron, boshJoylar]) // eslint-disable-line react-hooks/exhaustive-deps

  /* jins o'zgarsa tanlangan koyka mos kelmay qolishi mumkin */
  const joylar = useMemo(() => joylarUchun(v.jins, v.koyka_id), [joylarUchun, v.jins, v.koyka_id])
  useEffect(() => {
    if (!v.koyka_id) return
    const bor = boshJoylar(v.jins).some((g) =>
      g.koykalar.some((k) => String(k.id) === String(v.koyka_id)))
    if (!bor) set('koyka_id', '')
  }, [v.jins]) // eslint-disable-line react-hooks/exhaustive-deps

  /* Shu raqam allaqachon asosiy bemorga tegishlimi? */
  const takror = useMemo(
    () => oxshash.find((o) => !o.hamroh && faqatRaqam(o.telefon) === faqatRaqam(v.telefon)),
    [oxshash, v.telefon]
  )
  /* Eski bemor tanlangach telefoni ham, ismi ham tahrirlanadi — tanlov
     uzilmaydi, oʻzgargani uning kartasiga yoziladi
     (45_minus_puli_va_qayta_qabul.sql). Boshqa odam boʻlsa — "Bekor". */
  const telOzgardi = !!qayta && faqatRaqam(qayta.telefon) !== faqatRaqam(v.telefon)

  /* 42: ism yozilayotganda avval kelgan bemorlar taklif qilinadi */
  const [taklif, setTaklif] = useState([])
  const [taklifYop, setTaklifYop] = useState(false)
  useEffect(() => {
    const matn = `${v.familiya.trim()} ${v.ism.trim()}`.trim()
    if (qayta || taklifYop || v.familiya.trim().length < 3) { setTaklif([]); return }
    let bekor = false
    const t = setTimeout(async () => {
      const { data } = await db.bemorTaklif(matn)
      if (!bekor) setTaklif(data || [])
    }, 350)
    return () => { bekor = true; clearTimeout(t) }
  }, [v.familiya, v.ism, qayta, taklifYop])

  /* Eski bemor tanlandi: yangi tashrif + maʼlumotlari formaga.
     Tanlashdan oldin yozilganlari eslab qolinadi: tanlov almashsa yoki
     bekor qilinsa, oldingi odamning maʼlumoti formada qolib ketmaydi. */
  const tanlovOldin = useRef(null)
  function qaytaOl(o) {
    const chet = !!o.chet_el
    const davlat = UMUMIY_FUQAROLIK.includes(o.fuqaroligi) ? '' : (o.fuqaroligi || '')
    if (!qayta) tanlovOldin.current = Object.fromEntries(SHAXS_MAYDON.map((k) => [k, v[k]]))
    const p = tanlovOldin.current
    setQayta(o); setTaklif([]); setXato('')
    setV((s) => ({
      ...s,
      familiya: o.familiya || p.familiya, ism: o.ism || p.ism, jins: o.jins || p.jins,
      telefon: faqatRaqam(o.telefon).length >= 9 ? o.telefon : p.telefon,
      yosh: o.yosh != null ? String(o.yosh) : p.yosh,
      chet_el: chet,
      otasining_ismi: o.otasining_ismi || p.otasining_ismi,
      tugilgan_sana: o.tugilgan_sana || p.tugilgan_sana,
      tugilgan_yil: String(o.tugilgan_sana || o.tugilgan_yil || p.tugilgan_yil || '').slice(0, 4),
      davlat: chet ? davlat : '', viloyat: o.viloyat || '', tuman: o.tuman || '',
      mahalla: o.mahalla || p.mahalla, kocha: o.kocha || p.kocha,
      uy_raqami: o.uy_raqami || p.uy_raqami, kvartira: o.kvartira || p.kvartira
    }))
  }
  function qaytaBekor() {
    const p = tanlovOldin.current
    setQayta(null)
    if (p) setV((s) => ({ ...s, ...p }))
  }
  /* Telefon boʻyicha topilganda manzili ham kerak — toʻliq yozuvi olinadi */
  async function takrordanOl(o) {
    const { data, error } = await db.bemorTaklif(o.telefon)
    const toliq = (data || []).find((x) => x.id === o.id)
    /* chala yozuv bilan davom etilmaydi: saqlashda manzili oʻchib ketardi */
    if (toliq) qaytaOl(toliq)
    else setXato(error ? xatoMatni(error) : 'Bemorning eski maʼlumotlari olinmadi — qayta urinib koʻring.')
  }

  /* Eski bemorning oxirgi tashxisi ham toʻladi. Qoʻlda (yoki brondan)
     yozilgan tashxis bosib ketilmaydi; boshqa bemor tanlansa yoki
     tanlov bekor qilinsa, oʻzi toʻlgan tashxis olib tashlanadi. */
  const [eskiTashxis, setEskiTashxis] = useState(null)
  useEffect(() => {
    setEskiTashxis(null)
    if (!qayta?.id) return
    let bekor = false, qoyildi = ''
    db.oxirgiTashxis(qayta.id).then(({ data }) => {
      if (bekor || !data?.tashxis) return
      qoyildi = data.tashxis
      setEskiTashxis(data)
      setV((p) => (p.tashxis.trim() ? p : { ...p, tashxis: data.tashxis }))
    })
    return () => {
      bekor = true
      if (qoyildi) setV((p) => (p.tashxis === qoyildi ? { ...p, tashxis: '' } : p))
    }
  }, [qayta?.id])

  /* telefon bo'yicha mavjud bemorni qidiramiz — dublikat bo'lmasin */
  useEffect(() => {
    const raqam = v.telefon.replace(/\D/g, '')
    if (raqam.length < 9) { setOxshash([]); return }
    let bekor = false
    const t = setTimeout(async () => {
      const [o, b] = await Promise.all([
        db.bemorQidir(v.telefon.trim()),
        db.bronQidir(v.telefon.trim())
      ])
      if (bekor) return
      setOxshash(o.data || [])
      /* 19_bron_bogla.sql hali ishga tushmagan bo'lsa xato keladi —
         forma shundan buzilmasin, shunchaki ogohlantirish bo'lmaydi */
      setOchiqBron(b.error ? [] : (b.data || []))
    }, 400)
    return () => { bekor = true; clearTimeout(t) }
  }, [v.telefon])

  /* Bron bo'yicha kelgan bo'lsa yoki bronni e'tiborsiz qoldirish
     tanlangan bo'lsa — ogohlantirish ko'rsatilmaydi */
  const bronOgoh = useMemo(
    () => (bron || bronPisand ? null : ochiqBron[0] || null),
    [bron, bronPisand, ochiqBron]
  )

  /* Ogohlantirishdagi "Bron bo'yicha qabul qilish" — formani
     bronning sanalari, xonasi va tashxisi bilan to'ldiramiz. */
  function bronniOl(b) {
    const qism = String(b.ismi || '').trim().split(/\s+/)
    setV((s) => ({
      ...s,
      familiya: s.familiya || qism[0] || '',
      ism: s.ism || qism.slice(1).join(' ') || '',
      jins: b.jins || s.jins,
      kirish: b.kirish < bugun() ? bugun() : b.kirish,
      reja_chiqish: b.chiqish,
      tashxis: s.tashxis || b.tashxis || ''
    }))
    setBronSana(true)
    if (b.xona_id) {
      const g = boshJoylar(b.jins || v.jins)
        .find((x) => String(x.xona_id) === String(b.xona_id))
      if (g && g.koykalar[0]) {
        set('koyka_id', String(g.koykalar[0].id))
        setBronXabar(`Bron boʻyicha ${b.xona}-xona tanlandi.`)
      } else {
        setBronXabar(`Bronda ${b.xona}-xona kelishilgan edi, lekin hozir unda `
          + 'boʻsh koyka yoʻq — boshqa xona tanlang.')
      }
    } else {
      setBronXabar('Bron xonasiz edi — xonani shu yerdan tanlang.')
    }
    setBronPisand(true)
  }

  async function saqla() {
    setXato('')
    if (!v.familiya.trim() || !v.ism.trim()) return setXato('Familiya va ismni kiriting.')
    if (v.telefon.replace(/\D/g, '').length < 9) return setXato('Telefon raqamini toʻliq kiriting.')
    if (takror && takror.id !== qayta?.id) return setXato('Bu telefon raqami band. Mavjud bemorni oching yoki qayta qabul qiling.')
    if (v.tugilgan_yil && !yilTogri(v.tugilgan_yil)) return setXato('Tugʻilgan yilni toʻliq yozing, masalan 1966.')
    if (!v.yosh || Number(v.yosh) <= 0) return setXato('Yoshni yoki tugʻilgan yilni kiriting.')
    if (v.reja_chiqish <= v.kirish) return setXato('Rejadagi chiqish sanasi kirish sanasidan keyin boʻlishi kerak.')
    if (v.kirish > bugun() || (v.kirish === bugun() && v.kirishSoat > hozirSoat()))
      return setXato('Kelgan vaqti kelajakda boʻlishi mumkin emas.')
    if (!v.koyka_id) return setXato('Xonani tanlang. Bemor keyinroq kelsa — Bronlar boʻlimidan joy band qiling.')

    for (const h of hamrohlar) {
      const nom = ROL_NOM[h.roli].toLowerCase()
      if (!h.familiya.trim() || !h.ism.trim()) return setXato(`Hamroh (${nom}) familiya va ismini kiriting.`)
      if (!h.yosh || Number(h.yosh) <= 0) return setXato(`Hamroh (${nom}) yoshini kiriting.`)
      if (!h.koyka_id) return setXato(`Hamroh (${nom}) uchun ham koyka tanlang.`)
    }

    setBand(true)
    const { data, error } = await amal.bemorQabul({
      familiya: v.familiya.trim(), ism: v.ism.trim(), jins: v.jins,
      telefon: v.telefon.trim(), yosh: Number(v.yosh), chet_el: v.chet_el,
      koyka_id: v.koyka_id ? Number(v.koyka_id) : null,
      kirish: v.kirish, reja_chiqish: v.reja_chiqish,
      oldindan: v.oldindan ? Number(v.oldindan) : 0,
      bemor_id: qayta ? qayta.id : null,
      hamrohlar: hamrohlar.map((h) => ({
        roli: h.roli,
        familiya: h.familiya.trim(),
        ism: h.ism.trim(),
        jins: h.jins,
        yosh: Number(h.yosh),
        telefon: v.telefon.trim(),
        /* chet el qarovchiga ham qoʻshimcha narx qoʻshiladi
           (33_dam_muddati_va_kurs.sql) */
        chet_el: !!h.chet_el,
        koyka_id: h.koyka_id ? Number(h.koyka_id) : null
      }))
    })
    if (error) { setBand(false); return setXato(xatoMatni(error)) }

    let ogoh = ''
    /* Kelgan aniq vaqt. Bugun kiritilgan va soat oʻzgartirilmagan
       boʻlsa baza hozirgi soniyani oʻzi yozgan — soʻrov shart emas.
       Orqa sana yoki boshqa soat tanlangan boʻlsa — shu yoziladi.
       Hamrohlari ham shu vaqtga oʻtadi. */
    if (data && (v.kirish !== bugun() || v.soatOzgardi) && v.kirishSoat) {
      const { error: ve } = await amal.kirishVaqti(
        Number(data), `${v.kirish}T${v.kirishSoat}:00+05:00`)
      if (ve) ogoh = ` (kelgan soati yozilmadi: ${xatoMatni(ve)})`
    }

    /* Bron bo'yicha kelgan bo'lsa — bronni qabul qilindi deb belgilaymiz.
       Bemor allaqachon yozilgan, shuning uchun bu qadam xato bersa ham
       ro'yxatga olishni bekor qilmaymiz — faqat aytamiz. */
    /* Tashxis alohida yoziladi — bemor_qabul() imzosiga tegmaslik uchun.
       Bu qadam xato bersa ham bemor allaqachon ro'yxatda, shuning
       uchun ro'yxatga olishni bekor qilmaymiz, faqat aytamiz. */
    if (v.tashxis.trim() && data) {
      const { error: te } = await amal.tashxisYoz(Number(data), v.tashxis.trim())
      if (te) ogoh = ' (tashxis yozilmadi — kartadan qoʻshing)'
    }
    /* Otasining ismi, tugʻilgan sana, manzil — xuddi tashxis kabi
       alohida yoziladi. Hech biri to'ldirilmagan bo'lsa so'rov
       umuman yuborilmaydi. */
    if (qayta && data) {
      /* Eski bemor: formada qanday boʻlsa shunday yoziladi — xodim
         oʻchirgan maydon kartada ham boʻshaydi */
      const { error: me } = await amal.bemorTahrir(Number(data), {
        familiya: v.familiya.trim(), ism: v.ism.trim(),
        otasining_ismi: v.otasining_ismi.trim(),
        tugilgan_sana: v.tugilgan_sana || null, tugilgan_yil: v.tugilgan_yil,
        viloyat: v.viloyat.trim(), tuman: v.tuman.trim(),
        mahalla: v.mahalla.trim(), kocha: v.kocha.trim(),
        uy_raqami: v.uy_raqami.trim(), kvartira: v.kvartira.trim(),
        fuqaroligi: v.chet_el ? (v.davlat.trim() || UMUMIY_FUQAROLIK[0]) : UMUMIY_FUQAROLIK[1]
      })
      if (me) ogoh = ` (maʼlumotlaridagi tahrir yozilmadi: ${xatoMatni(me)})`
    }
    const malumotBorMi = v.otasining_ismi.trim() || v.tugilgan_sana || v.davlat.trim() || v.viloyat.trim()
      || v.tuman.trim() || v.mahalla.trim() || v.kocha.trim() || v.uy_raqami.trim() || v.kvartira.trim()
    if (!qayta && malumotBorMi && data) {
      const { error: me } = await amal.bemorMalumot(Number(data), {
        otasining_ismi: v.otasining_ismi.trim(),
        tugilgan_sana: v.tugilgan_sana || null,
        viloyat: v.viloyat.trim(), tuman: v.tuman.trim(),
        mahalla: v.mahalla.trim(), kocha: v.kocha.trim(),
        uy_raqami: v.uy_raqami.trim(), kvartira: v.kvartira.trim(),
        fuqaroligi: v.chet_el ? v.davlat.trim() : ''
      })
      if (me) ogoh = ' (qoʻshimcha maʼlumotlar yozilmadi — kartadan qoʻshing)'
    }
    /* Aniq sanasi nomaʼlum — faqat yili yoziladi (40_mijoz_talablari.sql) */
    if (!qayta && v.tugilgan_yil && !v.tugilgan_sana && data) {
      const { error: ye } = await amal.tugilganYil(Number(data), Number(v.tugilgan_yil))
      if (ye) ogoh = ` (tugʻilgan yili yozilmadi: ${xatoMatni(ye)})`
    }
    if (bron?.bron_id && data) {
      const { error: be } = await amal.bronQabulBelgila(bron.bron_id, Number(data))
      if (be) ogoh = ' (bron belgilanmadi — Bronlar boʻlimidan qoʻlda yoping)'
    }
    setBand(false)

    tugadi(
      (hamrohlar.length
        ? `${v.familiya} ${v.ism} va ${hamrohlar.length} ta hamrohi roʻyxatga olindi.`
        : `${v.familiya} ${v.ism} roʻyxatga olindi.`) +
      (bron ? ' Bron yopildi.' : '') + ogoh
    )
  }

  return (
    <Modal sarlavha={bron ? 'Bron boʻyicha qabul qilish' : 'Yangi bemorni roʻyxatga olish'}
      yop={yop} kenglik={620}
      amallar={<>
        <button className="btn" onClick={yop} disabled={band}>Bekor qilish</button>
        <button className="btn pri" onClick={saqla} disabled={band}>
          {band ? 'Saqlanmoqda…' : 'Roʻyxatga olish'}
        </button>
      </>}>
      {bron && (
        <div className="alert info" style={{ marginBottom: 14, display: 'block' }}>
          <b>{sana(bron.kirish)} ga qoʻyilgan bron</b>
          <p className="muted" style={{ margin: '4px 0 0' }}>
            {!bron.xona
              ? 'Xonasiz bron edi — endi xona tanlanadi. '
              : bronXonaBand
                ? `${bron.xona}-xona band qilingan edi, lekin hozir unda boʻsh koyka yoʻq — boshqa xona tanlang. `
                : `${bron.xona}-xona band qilingan — koyka shu xonadan tanlandi. `}
            Roʻyxatga olingach bron avtomatik yopiladi.
            {bron.izoh && <><br />Izoh: {bron.izoh}</>}
          </p>
        </div>
      )}
      {xato && <div className="alert err" style={{ marginBottom: 14 }}><span>▲</span><div>{xato}</div></div>}

      <div className="grid2">
        <div className="field">
          <label htmlFor="fam">Familiya</label>
          <input id="fam" value={v.familiya} onChange={(e) => set('familiya', e.target.value)} placeholder="Nazarov" />
        </div>
        <div className="field">
          <label htmlFor="ism">Ism</label>
          <input id="ism" value={v.ism} onChange={(e) => set('ism', e.target.value)} placeholder="Bekzod" />
        </div>
        {taklif.length > 0 && (
          <div className="field full">
            <div className="alert info" style={{ display: 'block' }}>
              <b>Avval kelganmi? Tanlasangiz maʼlumotlari oʻzi toʻladi</b>
              {taklif.slice(0, 5).map((o) => (
                <div className="row" key={o.id} style={{ marginTop: 8, flexWrap: 'nowrap' }}>
                  <span style={{ flex: 1, minWidth: 0 }}>
                    <b>{o.fish}{o.otasining_ismi && ` ${o.otasining_ismi}`}</b>
                    <span className="muted" style={{ display: 'block' }}>
                      {[o.yosh != null && `${o.yosh} yosh`, o.viloyat, o.tuman, o.telefon,
                        o.oxirgi_tashrif && `oxirgi tashrif ${sana(o.oxirgi_tashrif)}`]
                        .filter(Boolean).join(' · ')}
                    </span>
                  </span>
                  {o.yotibdi
                    ? <span className="pill booked">Hozir yotibdi</span>
                    : <button type="button" className="btn sm" onClick={() => qaytaOl(o)}>Tanlash</button>}
                </div>
              ))}
              <button type="button" className="matn" style={{ marginTop: 8 }}
                onClick={() => { setTaklif([]); setTaklifYop(true) }}>
                Bu yangi bemor — taklif kerak emas
              </button>
            </div>
          </div>
        )}

        <div className="field">
          <label>Jinsi</label>
          <div className="seg">
            <button type="button" className={v.jins === 'erkak' ? 'on erkak' : ''}
              onClick={() => set('jins', 'erkak')}>Erkak</button>
            <button type="button" className={v.jins === 'ayol' ? 'on ayol' : ''}
              onClick={() => set('jins', 'ayol')}>Ayol</button>
          </div>
        </div>
        <div className="field">
          <label htmlFor="yosh">Yoshi</label>
          <input id="yosh" type="number" min="0" max="120" value={v.yosh}
            onChange={(e) => set('yosh', e.target.value)} placeholder="45" />
          <div className="hint">
            Tarif yoshga qarab hisoblanadi. Tugʻilgan yil yoki sana kiritilsa oʻzi toʻladi.
          </div>
        </div>

        <div className="field full">
          <label htmlFor="tel">Telefon raqami</label>
          <input id="tel" type="tel" value={v.telefon} onChange={(e) => set('telefon', e.target.value)}
            placeholder="+998 90 000 00 00" />
          {takror && takror.id !== qayta?.id && (
            <div className="alert err" style={{ marginTop: 8, display: 'block' }}>
              <b>Bu raqam band — {takror.fish}</b>
              <p className="muted" style={{ margin: '3px 0 9px' }}>
                {takror.jins === 'erkak' ? 'Erkak' : 'Ayol'} · {takror.yosh} yosh
                {takror.oxirgi_tashrif && ` · oxirgi tashrif ${sana(takror.oxirgi_tashrif)}`}
              </p>
              <div className="row">
                <button type="button" className="btn sm" onClick={() => ochBemor(takror)}>
                  Kartasini ochish
                </button>
                <button type="button" className="btn pri sm" onClick={() => takrordanOl(takror)}>
                  Qayta qabul qilish
                </button>
              </div>
            </div>
          )}
          {/* 19_bron_bogla.sql: shu raqamga ochiq bron bormi.
              Xodim Bronlar ekraniga o'tmasdan yozayotgan bo'lsa
              ham, kelishilgan xona, sana va tashxis yo'qolmasin. */}
          {bronOgoh && (
            <div className="alert warn" style={{ marginTop: 8, display: 'block' }}>
              <b>Bu raqamga bron qilingan — {bronOgoh.ismi}</b>
              <p className="muted" style={{ margin: '3px 0 9px' }}>
                {sana(bronOgoh.kirish)} – {sana(bronOgoh.chiqish)}
                {bronOgoh.xona ? ` · ${bronOgoh.xona}-xona` : ' · xonasiz'}
                {bronOgoh.kishi > 1 && ` · ${bronOgoh.kishi} kishi`}
                {bronOgoh.tashxis && <><br />Tashxis: {bronOgoh.tashxis}</>}
                {bronOgoh.izoh && <><br />Izoh: {bronOgoh.izoh}</>}
              </p>
              <div className="row">
                <button type="button" className="btn pri sm" onClick={() => bronniOl(bronOgoh)}>
                  Bron boʻyicha qabul qilish
                </button>
                <button type="button" className="btn sm" onClick={() => setBronPisand(true)}>
                  Bu boshqa odam
                </button>
              </div>
            </div>
          )}
          {qayta && (
            <div className="alert ok" style={{ marginTop: 8 }}>
              <span>✓</span>
              <div>
                <b>{qayta.fish}</b> uchun yangi tashrif ochiladi, tarixi saqlanadi. Maʼlumotlari
                formaga toʻldirildi — oʻzgargani boʻlsa shu yerda tuzating, kartasi ham yangilanadi.
                {telOzgardi && <><br />Telefoni almashadi: {qayta.telefon} → <b>{v.telefon}</b></>}{' '}
                <button type="button" className="btn sm" style={{ marginLeft: 6 }}
                  onClick={qaytaBekor}>Bekor</button>
              </div>
            </div>
          )}
        </div>

        <div className="field full">
          <label htmlFor="chet">Fuqaroligi</label>
          <select id="chet" value={v.chet_el ? '1' : '0'} onChange={(e) =>
            /* boshqa roʻyxatga oʻtdi — eski joy nomi qolib ketmasin */
            setV((p) => ({ ...p, chet_el: e.target.value === '1', davlat: '', viloyat: '', tuman: '' }))}>
            <option value="0">Oʻzbekiston</option>
            <option value="1">Chet el fuqarosi</option>
          </select>
        </div>

        {/* 27_bemor_malumotlari.sql: bemor kartasida chiqadigan
            qo'shimcha ma'lumotlar. Hammasi ixtiyoriy — bo'sh
            qoldirilsa kartada qo'lda to'ldirish uchun joy qolaveradi. */}
        <div className="field">
          <label htmlFor="otasi">Otasining ismi</label>
          <input id="otasi" value={v.otasining_ismi}
            onChange={(e) => set('otasining_ismi', e.target.value)} placeholder="Baxtiyorovich" />
        </div>
        <div className="field">
          <label htmlFor="tugyil">Tugʻilgan yili</label>
          <input id="tugyil" type="number" min="1900" max={new Date().getFullYear()}
            value={v.tugilgan_yil} placeholder="1966"
            onChange={(e) => {
              const yil = e.target.value
              setV((p) => ({
                ...p, tugilgan_yil: yil,
                /* sana boshqa yilniki boʻlib qolmasin */
                tugilgan_sana: p.tugilgan_sana.slice(0, 4) === yil ? p.tugilgan_sana : '',
                yosh: yilTogri(yil) ? String(new Date().getFullYear() - Number(yil)) : p.yosh
              }))
            }} />
          <div className="hint">Aniq kuni nomaʼlum boʻlsa — faqat yilini yozish yetarli.</div>
        </div>
        <div className="field">
          <label htmlFor="tugsana">Tugʻilgan sanasi (aniq boʻlsa)</label>
          <input id="tugsana" type="date" value={v.tugilgan_sana} max={bugun()}
            onChange={(e) => {
              /* Sana kiritilishi bilan yoshi ham toʻladi — registrator
                 uni ikkinchi marta yozib oʻtirmaydi. Sana tozalansa
                 yozilgan yosh joyida qolaveradi (tarif shunga bogʻliq). */
              const kun = e.target.value
              const y = yoshHisobla(kun)
              setV((p) => ({ ...p, tugilgan_sana: kun, tugilgan_yil: kun ? kun.slice(0, 4) : p.tugilgan_yil,
                yosh: y != null ? String(y) : p.yosh }))
            }} />
          <div className="hint">Kiritilsa yoshi oʻzi hisoblanadi.</div>
        </div>

        <Hudud id="yb" chet_el={v.chet_el} davlat={v.davlat} viloyat={v.viloyat} tuman={v.tuman}
          ozgar={(x) => setV((p) => ({ ...p, ...x }))} />

        <div className="field">
          <label htmlFor="mfy">Mahalla</label>
          <input id="mfy" value={v.mahalla} onChange={(e) => set('mahalla', e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="koch">Koʻcha</label>
          <input id="koch" value={v.kocha} onChange={(e) => set('kocha', e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="uy">Uy raqami</label>
          <input id="uy" value={v.uy_raqami} onChange={(e) => set('uy_raqami', e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="kv">Kvartira</label>
          <input id="kv" value={v.kvartira} onChange={(e) => set('kvartira', e.target.value)} />
        </div>

        <div className="field">
          <label htmlFor="kir">Kirish sanasi</label>
          <input id="kir" type="date" value={v.kirish} onChange={(e) => set('kirish', e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="kirsoat">Kelgan vaqti</label>
          <input id="kirsoat" type="time" value={v.kirishSoat}
            onChange={(e) => setV((p) => ({ ...p, kirishSoat: e.target.value, soatOzgardi: true }))} />
          <div className="hint">
            {ref_.muolajaSoat != null
              ? `Kuniga 2 ta muolaja: ${ref_.muolajaSoat}:00 gacha kelsa kelgan kuni toʻliq, keyin kelsa yarim kun hisoblanadi.`
              : 'Hisob 24 soatlik sutka bilan: shu soatdan boshlab har 24 soat — 1 sutka.'}
          </div>
        </div>
        <div className="field">
          <label htmlFor="rej">Rejadagi chiqish</label>
          <input id="rej" type="date" value={v.reja_chiqish} min={qoshKun(v.kirish, 1)}
            onChange={(e) => set('reja_chiqish', e.target.value)} />
          <div className="hint">1 kurs = {ref_.kursKun} kun. Chiqish sanasi — kirgan kunidan {ref_.kursKun} kun keyin.</div>
        </div>

        <div className="field full">
          <label htmlFor="koyka">Xona va koyka</label>
          <select id="koyka" value={v.koyka_id} onChange={(e) => set('koyka_id', e.target.value)}>
            <option value="">— xonani tanlang —</option>
            {joylar.map((g) => (
              <optgroup key={g.xona_id} label={`${g.xona}-xona · ${g.bolim}`}>
                {g.koykalar.map((k) => (
                  <option key={k.id} value={k.id}>{g.xona}-xona · {k.raqam}-koyka</option>
                ))}
              </optgroup>
            ))}
          </select>
          <div className="hint">
            {bronXabar ? <b>{bronXabar}</b> : joylar.length === 0
              ? 'Bu jins uchun boʻsh joy yoʻq. Bemor keyinroq kelsa — Bronlar boʻlimidan joy band qiling.'
              : 'Xona tanlash majburiy. Roʻyxatda faqat jinsi mos keladigan boʻsh koykalar bor.'}
          </div>
        </div>

        <div className="field full">
          <label htmlFor="tash">Kasallik tashxisi</label>
          <input id="tash" value={v.tashxis} onChange={(e) => set('tashxis', e.target.value)}
            placeholder="Bel ogʻrigʻi, osteoxondroz" />
          <div className="hint">
            {eskiTashxis && v.tashxis === eskiTashxis.tashxis
              ? <b>Oldingi tashrifidan olindi ({sana(eskiTashxis.kirish_sana)}) — tekshiring, kerak boʻlsa oʻzgartiring.</b>
              : eskiTashxis
                ? <>Oldingi tashrifida ({sana(eskiTashxis.kirish_sana)}): <b>{eskiTashxis.tashxis}</b>{' '}
                  <button type="button" className="matn"
                    onClick={() => set('tashxis', eskiTashxis.tashxis)}>shuni qoʻyish</button></>
                : 'Kasallik varaqasiga bosilib chiqadi. Keyin oʻzgartirsa boʻladi.'}
          </div>
        </div>

        {/* Oldindan toʻlov — kassa ishi. Registrator pulga tegmaydi. */}
        {can('pul') && (
          <div className="field full">
            <label htmlFor="old">Oldindan toʻlov (ixtiyoriy)</label>
            <input id="old" type="number" min="0" step="10000" value={v.oldindan}
              onChange={(e) => set('oldindan', e.target.value)} placeholder="0" />
          </div>
        )}
      </div>

      {/* ---------- hamrohlar ---------- */}
      <div className="bolim-bosh">
        <h4>Hamrohlar</h4>
        <span className="sp" />
        <button type="button" className="btn sm" onClick={() => hQosh('farzand')}>+ Farzand</button>
        <button type="button" className="btn sm" onClick={() => hQosh('qarovchi')}>+ Qarovchi</button>
      </div>

      {hamrohlar.length === 0 ? (
        <div className="hint">
          Farzand yoki qarovchi shu yerda qoʻshiladi — ular avtomatik shu bemorga biriktiriladi.
          Telefon raqami bemornikidan olinadi.
        </div>
      ) : hamrohlar.map((h) => {
        const hJoylar = joylarUchun(h.jins, h.koyka_id)
        const jinsFarq = h.jins !== v.jins
        return (
          <div className="hamroh" key={h.kalit}>
            <div className="hamroh-h">
              <span className={`pill ${h.roli === 'qarovchi' ? 'booked' : 'free'}`}>
                {ROL_NOM[h.roli]}
              </span>
              <span className="sp" />
              <button type="button" className="btn icon sm" onClick={() => hOchir(h.kalit)}
                aria-label="Olib tashlash">
                <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor"
                  strokeWidth="2.2" strokeLinecap="round"><path d="M18 6 6 18M6 6l12 12" /></svg>
              </button>
            </div>
            <div className="grid2">
              <div className="field">
                <label>Familiya</label>
                <input value={h.familiya} onChange={(e) => hSet(h.kalit, 'familiya', e.target.value)} />
              </div>
              <div className="field">
                <label>Ism</label>
                <input value={h.ism} onChange={(e) => hSet(h.kalit, 'ism', e.target.value)} />
              </div>
              <div className="field">
                <label>Jinsi</label>
                <div className="seg">
                  <button type="button" className={h.jins === 'erkak' ? 'on erkak' : ''}
                    onClick={() => hSet(h.kalit, 'jins', 'erkak')}>Erkak</button>
                  <button type="button" className={h.jins === 'ayol' ? 'on ayol' : ''}
                    onClick={() => hSet(h.kalit, 'jins', 'ayol')}>Ayol</button>
                </div>
              </div>
              <div className="field">
                <label>Yoshi</label>
                <input type="number" min="0" max="120" value={h.yosh}
                  onChange={(e) => hSet(h.kalit, 'yosh', e.target.value)} />
              </div>
              <div className="field">
                <label>Fuqaroligi</label>
                <select value={h.chet_el ? '1' : '0'}
                  onChange={(e) => hSet(h.kalit, 'chet_el', e.target.value === '1')}>
                  <option value="0">Oʻzbekiston</option>
                  <option value="1">Chet el fuqarosi</option>
                </select>
                <div className="hint">Chet el boʻlsa narxga qoʻshimcha qoʻshiladi.</div>
              </div>
              <div className="field full">
                <label>Xona va koyka</label>
                <select value={h.koyka_id} onChange={(e) => hSet(h.kalit, 'koyka_id', e.target.value)}>
                  <option value="">— koykani tanlang —</option>
                  {hJoylar.map((g) => (
                    <optgroup key={g.xona_id} label={`${g.xona}-xona · ${g.bolim}`}>
                      {g.koykalar.map((k) => (
                        <option key={k.id} value={k.id}>{g.xona}-xona · {k.raqam}-koyka</option>
                      ))}
                    </optgroup>
                  ))}
                </select>
                {jinsFarq && (
                  <div className="hint">
                    Bemordan boshqa jinsda — birga faqat aralash (Oilaviy yoki Premium)
                    boʻlim xonasida yotishi mumkin.
                  </div>
                )}
              </div>
            </div>
          </div>
        )
      })}
    </Modal>
  )
}

/* ============================================================
   BEMOR KARTASI
   ============================================================ */
function BemorKarta({ y, rol, can, kursKun, ochish, yop, tugadi, yangila }) {
  const [xato, setXato] = useState('')
  const [band, setBand] = useState(false)

  const [hamroh, setHamroh] = useState([])
  const [aylantir, setAylantir] = useState(false)
  const [qarovchigaAylantir, setQarovchigaAylantir] = useState(false)
  const [damBand, setDamBand] = useState(false)
  /* Dam olish / yangi kurs oynasi: null | 'dam' | 'kurs' */
  const [damPanel, setDamPanel] = useState(null)
  const [damSana, setDamSana] = useState(bugun())
  const [damTugash, setDamTugash] = useState(qoshKun(bugun(), 2))
  const [kursReja, setKursReja] = useState('')
  const [tab, setTab] = useState('malumot')
  /* karta qaysi varagʻi koʻrsatilyapti/chiqarilyapti: 'tash' yoki 'ich' */
  const [tomon, setTomon] = useState('tash')

  const kartaChop = useCallback((t) => {
    const nom = t === 'tash' ? 'tashqi varaq'
      : t === 'ich' ? 'ichki varaq' : 'ikkala varaq'
    chopEt({
      html: kartaHtml(y, t), css: kartaCss,
      sarlavha: `Kasallik varaqasi — ${y.fish} (${nom})`
    })
  }, [y])

  const qarz = Number(y.qarz) || 0
  const faol = y.holat === 'yotmoqda'

  /* OLDINDAN TO'LOV ≠ ORTIQCHA TO'LOV.
     Yotgan bemor butun kursni oldindan to'lagan bo'lsa, hisob
     kunlar bo'yicha o'sib boradi — "to'langan > hisob" holati
     normal, pul qaytarilmaydi: u kursni yotib o'taydi.
       ortiqcha    — chiqib ketgan bemorda: hisob muzlagan,
                     farq rostdan bemorniki, qaytarilishi kerak.
       qaytariladi — yotgan bemorda: BUGUN ketsa qancha qaytishi.
                     Ogohlantirish emas, faqat tavsiya. Qaytarish va
                     chiqarish — ikki alohida amal (44). */
  const farq = Math.max(0, (Number(y.tolangan) || 0) - (Number(y.umumiy) || 0))
  const ortiqcha = faol ? 0 : farq
  const qaytariladi = faol ? farq : 0

  const [qaytarmasdan, setQaytarmasdan] = useState(false)
  const [sabab, setSabab] = useState('')
  /* Xato yozuvni oʻchirish — faqat adminda */
  const [ochirOchiq, setOchirOchiq] = useState(false)
  const [ochirSabab, setOchirSabab] = useState('')
  /* Butunlay oʻchirish — toʻlovlari bilan. Ikki bosqichli tasdiq:
     avval tugma bosiladi, keyin ogohlantirish chiqadi. */
  const [butunlay, setButunlay] = useState(false)
  /* Chiqarish tasdig'i: bemorda qaytmagan pul qolsa ochiladi */
  const [chiqarOchiq, setChiqarOchiq] = useState(false)
  /* Toʻlov boʻlimi darhol qaytarish formasi bilan ochilsin */
  const [qaytarOch, setQaytarOch] = useState(0)
  const qaytarishgaOt = () => { setPanel(null); setChiqarOchiq(false); setQaytarOch((n) => n + 1); setTab('tolov') }
  /* "Amallar" dan ochilgan forma: null | 'chegirma' | 'dam' | 'ayir' | 'ketgan' */
  const [panel, setPanel] = useState(null)

  useEffect(() => {
    if (!y.hamroh_soni) return
    let bekor = false
    db.hamrohlar(y.yotqizish_id).then(({ data }) => { if (!bekor) setHamroh(data || []) })
    return () => { bekor = true }
  }, [y.yotqizish_id, y.hamroh_soni])

  async function qarovchidanBemorga() {
    setXato(''); setBand(true)
    const { data, error } = await amal.qarovchiniBemorga(y.yotqizish_id)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    const r = (data || [])[0]
    /* Endi bu "bemor" — kartasi uchun otasining ismi, tugʻilgan
       sanasi, manzili kerak boʻladi. Xabar bilan birga shu forma
       darhol ochiladi, unutilib qolmasin. */
    if (yangila) yangila(r && can('pul')
      ? `${y.fish} bemorga aylantirildi. ${r.qarovchi_kuni} kun qarovchi (${som(r.qarovchi_puli)}) + yangi kurs (${som(r.bemor_puli)}) = ${som(r.yangi_summa)}.`
      : `${y.fish} bemorga aylantirildi.`)
    ochish('malumotTahrir')
  }

  async function bemordanQarovchiga() {
    setXato(''); setBand(true)
    const { data, error } = await amal.bemorniQarovchiga(y.yotqizish_id)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    const r = (data || [])[0]
    setQarovchigaAylantir(false)
    tugadi(r
      ? `${y.fish} qarovchiga aylantirildi. ${r.bemor_kuni} kun davolanish (${som(r.bemor_puli)}) hisoblandi.`
      : `${y.fish} qarovchiga aylantirildi.`)
  }

  /* DAVOLANISH <-> DAM OLISH — joriy bosqich muzlaydi (qarz bo'lsa
     xatolik chiqadi, avval to'lov qabul qilish kerak), yangi bosqich
     berilgan sanadan boshlanadi (33_dam_muddati_va_kurs.sql).
       opt.sana   — yangi bosqich qaysi kundan
       opt.tugash — dam olish rejadagi tugashi
       opt.reja   — yangi kursning rejadagi chiqish sanasi */
  async function holatniOzgartir(yangiHolat, opt = {}) {
    setXato(''); setDamBand(true)
    const { data, error } = await amal.holatOzgartir(y.yotqizish_id, yangiHolat, opt)
    setDamBand(false)
    if (error) return setXato(xatoMatni(error))
    setDamPanel(null)
    const r = (data || [])[0]
    const nima = yangiHolat === 'dam_olish'
      ? (r?.dam_tugash ? `dam olmoqda — ${sana(r.dam_tugash)} gacha` : 'dam olmoqda')
      : `${r?.kurs_raqam || ''}-kurs boshlandi`
    tugadi(r
      ? `${y.fish}: ${r.yakunlangan_kun} kunlik oldingi bosqich ${som(r.yakunlangan_summa)} qilib hisoblandi. Endi: ${nima}.`
      : `${y.fish} holati oʻzgartirildi.`)
  }

  const qarovchi = y.roli === 'qarovchi'
  const keyingiKurs = (Number(y.kurs_raqam) || 1) + 1
  /* 42: dam olishga chiqqanda toʻxtagan kursdan qolgan kun */
  const qolganKun = y.toxtagan_kun == null ? 0 : Math.max(0, (kursKun || 0) - Number(y.toxtagan_kun))

  function panelOch(tur, kun = 0) {
    setXato(''); setPanel(null)
    setDamSana(bugun())
    setDamTugash(qoshKun(bugun(), 2))
    setKursReja(qoshKun(bugun(), kun))
    setDamPanel(tur)
  }

  async function kursniDavomEt() {
    setXato(''); setDamBand(true)
    const { data, error } = await amal.kursniDavom(y.yotqizish_id, damSana, kursReja)
    setDamBand(false)
    if (error) return setXato(xatoMatni(error))
    const r = (data || [])[0]
    tugadi(`${y.fish}: ${r.dam_kun} kun dam olish ${som(r.dam_summa)} hisoblandi, `
      + `davom etdi — ${r.qolgan_kun} kun qolgan.`)
  }

  /* sana = null — rejani bekor qilish */
  async function damniRejala(kun) {
    setXato(''); setDamBand(true)
    const { error } = await amal.damRejala(y.yotqizish_id, kun, kun ? damTugash : null)
    setDamBand(false)
    if (error) return setXato(xatoMatni(error))
    setDamPanel(null)
    yangila(kun ? `${y.fish}: dam olish ${sana(kun)} dan rejalashtirildi.`
      : `${y.fish}: dam olish rejasi bekor qilindi.`)
  }

  /* CHIQARISH — pul qaytarmaydi (44_qaytarish_va_sana.sql). Bemorda
     qaytmagan pul qolayotgan boʻlsa avval shuni aytib, tasdiq soʻraymiz. */
  async function chiqar(tasdiq = false) {
    setXato(''); setPanel(null)
    if (qaytariladi > 0 && !tasdiq) return setChiqarOchiq(true)
    setBand(true)
    const { error } = await amal.bemorChiqar(y.yotqizish_id)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    tugadi(`${y.fish} chiqarildi.`
      + (qaytariladi > 0 ? ` ${som(qaytariladi)} qaytarilishi kerak — kartasidan qaytariladi.` : ''))
  }

  /* Chiqib ketgan bemorda ortiqcha qolgan bo'lsa — faqat hisobni yopamiz */
  async function hisobgaOtkaz() {
    if (!sabab.trim()) return setXato('Sababni yozing — pul bemorga qaytarilmayapti.')
    setXato(''); setBand(true)
    const { data, error } = await amal.ortiqchaHisobga(y.yotqizish_id, sabab.trim())
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    setQaytarmasdan(false)
    tugadi(`${som(data ?? ortiqcha)} xizmat hisobiga oʻtkazildi — hisob yopildi.`)
  }

  /* XATO YOZUVNI OʻCHIRISH (faqat admin)
     Toʻlovi boʻlmasa baza yozuvni butunlay oʻchiradi, toʻlov
     boʻlsa — "bekor" deb belgilaydi. Qaysi yoʻl bilan ketgani
     javobdagi xabarda aytiladi. */
  async function ochir() {
    setXato(''); setBand(true)
    const { data, error } = await amal.bemorOchir(
      y.yotqizish_id, ochirSabab.trim() || null)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    const r = (data || [])[0]
    setOchirOchiq(false)
    tugadi(r?.xabar || `${y.fish} oʻchirildi.`)
  }

  /* BUTUNLAY OʻCHIRISH — toʻlovlari bilan bazadan yoʻqoladi.
     Bekor qilingan yozuvdan ham shu yoʻl bilan qutuladi va
     telefon raqami boʻshaydi (35_toliq_ochirish.sql). */
  async function butunlayOchir() {
    if (!ochirSabab.trim()) return setXato('Butunlay oʻchirish uchun sabab yozing.')
    setXato(''); setBand(true)
    const { data, error } = await amal.bemorButunlayOchir(
      y.yotqizish_id, ochirSabab.trim())
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    const r = (data || [])[0]
    setOchirOchiq(false); setButunlay(false)
    tugadi(r?.xabar || `${y.fish} butunlay oʻchirildi.`)
  }

  /* KAM ISHLATILADIGAN AMALLAR — hammasi bitta "Amallar" menyusida.
     Tanlangani kartaning oʻzida, bitta forma boʻlib ochiladi. */
  const forma = (tur) => { setXato(''); setChiqarOchiq(false); setDamPanel(null); setTab('malumot'); setPanel(tur) }
  const kunTuzatsa = faol && ['bemor', 'qarovchi'].includes(y.roli) && y.xonada
    && can('dam_olish') && y.holat_turi !== 'dam_olish'
  const guruhlar = [
    { nom: 'Pul', amallar: [
      ...(can('tolov') && y.holat !== 'bekor' && Number(y.tolangan) > 0
        ? [{ n: 'Pulni qaytarish', bos: qaytarishgaOt }] : []),
      ...(faol && rol === 'super_admin'
        ? [{ n: y.chegirma_turi ? 'Chegirmani oʻzgartirish' : 'Bepul davolash yoki chegirma',
             bos: () => forma('chegirma') }] : [])
    ] },
    { nom: 'Kun va sana', amallar: [
      ...(faol && can('uzaytir')
        ? [{ n: 'Muddatni oʻzgartirish', izoh: 'rejadagi chiqish sanasi', bos: () => ochish('uzaytir') }] : []),
      ...(kunTuzatsa ? [
        { n: 'Bir kun dam olgan', izoh: 'shu kun dam olish narxida', bos: () => forma('dam') },
        { n: 'Bir kunni hisobdan ayirish', izoh: 'shu kun uchun pul olinmaydi', bos: () => forma('ayir') }
      ] : []),
      ...(rol === 'super_admin' && y.holat === 'chiqdi' && y.xonada
        ? [{ n: 'Ketgan sanani oʻzgartirish', bos: () => forma('ketgan') }] : [])
    ] }
  ]

  /* Toʻlov tarixi faqat pulni koʻradiganlarga */
  const TABLAR = [
    { k: 'malumot', n: 'Maʼlumot' },
    { k: 'karta', n: 'Karta olish' },
    ...(can('pul') ? [{ k: 'tolov', n: 'Toʻlov tarixi' }] : [])
  ]

  return (
    <Modal sarlavha="Bemor kartasi" yop={yop} kenglik={560}
      amallar={
        tab === 'karta' ? (
          <>
            <button className="btn" onClick={yop}>Yopish</button>
            {TOMONLAR.map((t) => (
              <button key={t.k}
                className={'btn' + (t.k === tomon ? ' pri' : '')}
                onClick={() => { setTomon(t.k); kartaChop(t.k) }}>
                {t.n}
              </button>
            ))}
          </>
        ) : (
          <>
            {/* kuzatuvchida amal yoʻq — boʻsh panel qolmasin */}
            {(tab === 'tolov' || !faol || !(can('uzaytir') || can('chiqar') || can('tolov'))) && (
              <button className="btn" onClick={yop}>Yopish</button>
            )}
            <AmallarMenyu guruhlar={guruhlar} />
            {/* Qarz bo'lsa chiqarish yopiq. Kassirni boshi berk ko'chada
                qoldirmaslik uchun to'g'ridan-to'g'ri to'lovga o'tkazamiz. */}
            {tab === 'malumot' && faol && can('tolov') && qarz > 0 && (
              <button className="btn pri" onClick={() => setTab('tolov')}>
                Toʻlov qabul qilish
              </button>
            )}
            {tab === 'malumot' && faol && can('chiqar') && (
              <button className="btn dan" onClick={() => chiqar()}
                disabled={band || qarz > 0 || chiqarOchiq}
                title={qarz > 0 ? 'Qarzdorlik mavjud'
                  : chiqarOchiq ? 'Tasdiqni toʻldiring' : undefined}>
                {band ? '…' : 'Chiqarish'}
              </button>
            )}
          </>
        )
      }>

      <div className="karta-bosh">
        <div>
          <h3>{y.fish}{y.otasining_ismi && <> {y.otasining_ismi}</>}</h3>
          <div className="muted">
            {y.jins === 'erkak' ? 'Erkak' : 'Ayol'} · {y.yosh} yosh
            {y.roli !== 'bemor' && ` · ${ROL_NOM[y.roli]}`}
            {y.chet_el && ' · chet el fuqarosi'}
          </div>
          {y.asosiy_fish && (
            <div className="muted" style={{ marginTop: 2 }}>
              <b>{y.asosiy_fish}</b> ning {ROL_NOM[y.roli].toLowerCase()}i
            </div>
          )}
        </div>
        <div className="row" style={{ gap: 6, flexWrap: 'nowrap' }}>
          {faol && y.holat_turi === 'dam_olish' && (
            <span className="pill partial">Dam olmoqda</span>
          )}
          <ChegirmaPill y={y} />
          <HolatPill y={y} />
        </div>
      </div>

      <div className="tablar">
        {TABLAR.map((t) => (
          <button key={t.k} className={`tab${tab === t.k ? ' on' : ''}`}
            onClick={() => { setQaytarOch(0); setPanel(null); setTab(t.k) }}>{t.n}</button>
        ))}
      </div>

      {xato && <div className="alert err" style={{ marginBottom: 12 }}><span>▲</span><div>{xato}</div></div>}

      {tab === 'karta' && (
        <KartaTab y={y} tomon={tomon} setTomon={setTomon} chop={kartaChop} />
      )}
      {tab === 'tolov' && <TolovTab key={qaytarOch} y={y} can={can} kursKun={kursKun} qaytarOch={qaytarOch} yangila={yangila || tugadi} />}

      {tab === 'malumot' && <>
      <dl className="dl">
        <dt>Telefon</dt>
        <dd><a href={`tel:${(y.telefon || '').replace(/\s/g, '')}`}>{y.telefon || '—'}</a></dd>
        <dt>Joyi</dt>
        <dd>{y.xonada ? `${y.bolim} · ${y.xona}-xona · ${y.koyka}-koyka` : 'Joylashtirilmagan'}</dd>
        <dt>Kirgan</dt>
        <dd><KelganVaqti y={y} can={can} faol={faol} yangila={yangila} /></dd>
        <dt>Reja boʻyicha</dt><dd>{sana(y.reja_chiqish)}</dd>
        {y.haqiqiy_chiqish && (
          <>
            <dt>Haqiqatda chiqqan</dt>
            <dd>
              {sana(y.haqiqiy_chiqish)}
              {y.reja_farqi < 0 && <span className="pill booked" style={{ marginLeft: 8 }}>
                {Math.abs(y.reja_farqi)} kun erta</span>}
              <KetganSana y={y} ochiq={panel === 'ketgan'} yop={() => setPanel(null)} pul={can('pul')} yangila={yangila} />
            </dd>
          </>
        )}
        <dt>{y.yarim_kun ? 'Yotgan kun' : 'Yotgan sutka'}</dt><dd className="num">{kunMatn(y)}</dd>
        <dt>Tashxis</dt>
        <dd><Tashxis y={y} can={can} yangila={yangila} /></dd>
      </dl>

      {can('royxat') && (
        <button className="btn sm" style={{ marginBottom: 10 }}
          onClick={() => ochish('malumotTahrir')}>
          Ism-familiya, otasining ismi, tugʻilgan yili, manzil — tahrirlash
        </button>
      )}

      {can('pul') && (
        <div className="pul pul4">
          <div><span>Kurs boʻyicha</span><b className="num muted">{som(kursJami(y, kursKun))}</b></div>
          <div><span>{y.holat === 'chiqdi' ? 'Yakuniy' : 'Hozirgacha'}</span>
            <b className="num">{som(y.umumiy)}</b></div>
          <div><span>Toʻlangan</span><b className="num" style={{ color: 'var(--free)' }}>{som(y.tolangan)}</b></div>
          {ortiqcha > 0 ? (
            <div><span>Qaytariladi</span>
              <b className="num" style={{ color: 'var(--partial)' }}>{som(ortiqcha)}</b></div>
          ) : (
            <div><span>Qarz</span><b className="num" style={{ color: qarz > 0 ? 'var(--full)' : 'var(--ink-3)' }}>
              {som(qarz)}</b></div>
          )}
        </div>
      )}
      {can('pul') && <ChegirmaSatr y={y} />}
      {panel === 'chegirma' && (
        <ChegirmaForma y={y} kursToliq={kursToliq(y, kursKun)} yop={() => setPanel(null)} yangila={yangila} />
      )}
      {can('pul') && faol && y.xonada && Number(y.umumiy) < kursJami(y, kursKun) && (
        <div className="hint" style={{ marginTop: 8 }}>
          {y.yarim_kun
            ? <>Hisob muolajalar soniga qarab: 1 muolaja — yarim kun, hozir {kunMatn(y)} kun. Bemor hozir ketsa</>
            : <>Hisob 24 soatlik sutka boʻyicha boradi — hozir {y.yotgan_kun} sutka. Bemor hozir ketsa</>}{' '}
          shu summani toʻlab qarzsiz chiqadi; kursni oxirigacha yotsa {som(kursJami(y, kursKun))} boʻladi.
        </div>
      )}

      {hamroh.length > 0 && (
        <div className="hamroh-royxat">
          <div className="bolim-bosh"><h4>Hamrohlari</h4></div>
          {hamroh.map((h) => (
            <div className="hamroh-qator" key={h.yotqizish_id}>
              <span className={`pill ${h.roli === 'qarovchi' ? 'booked' : 'free'}`}>
                {ROL_NOM[h.roli]}
              </span>
              <div className="body">
                <div className="nm">{h.fish}</div>
                <div className="sb">
                  {h.jins === 'erkak' ? 'Erkak' : 'Ayol'} · {h.yosh} yosh
                  {h.xona ? ` · ${h.xona}-xona · ${h.koyka}-koyka` : ' · xonasiz'}
                </div>
              </div>
              {can('pul') && <span className="num muted">{som(h.summa)}</span>}
            </div>
          ))}
        </div>
      )}

      {faol && y.roli === 'bemor' && can('royxat') && (
        <div className="row" style={{ marginTop: 14, gap: 8 }}>
          <button className="btn sm" onClick={() => ochish('hamrohQosh', { roli: 'qarovchi' })}>
            + Qarovchi qoʻshish
          </button>
          <button className="btn sm" onClick={() => ochish('hamrohQosh', { roli: 'farzand' })}>
            + Farzand qoʻshish
          </button>
        </div>
      )}

      {faol && y.roli === 'qarovchi' && can('royxat') && (
        aylantir ? (
          <div className="alert info" style={{ marginTop: 14, display: 'block' }}>
            <b>Qarovchi ham davolanadi — bemorga aylanadi</b>
            <p className="muted" style={{ margin: '4px 0 10px' }}>
              Qarovchi sifatida yotgan kunlari kunlik hisobda qoʻshiladi, soʻng bugundan
              boshqa bemorlar bilan bir xil narxda davolanish kursi boshlanadi. Chiqish sanasi ham yangilanadi.
            </p>
            <div className="row">
              <button className="btn sm" onClick={() => setAylantir(false)} disabled={band}>Bekor</button>
              <button className="btn pri sm" onClick={qarovchidanBemorga} disabled={band}>
                {band ? '…' : 'Tasdiqlash'}
              </button>
            </div>
          </div>
        ) : (
          <button className="btn block" style={{ marginTop: 14 }} onClick={() => setAylantir(true)}>
            Davolanishni boshlash (bemorga aylantirish)
          </button>
        )
      )}

      {/* DAVOLANISH <-> DAM OLISH (28_dam_olish.sql + 33_dam_muddati_va_kurs.sql).
          Faqat asosiy bemorga, xonada yotganida. Qarz bo'lsa baza o'zi rad
          qiladi — xato xabarida "avval to'lovni qabul qiling" deb chiqadi.
          Bemorni CHIQARMASDAN keyingi kurs shu yerdan boshlanadi. */}
      {faol && ['bemor', 'qarovchi'].includes(y.roli) && y.xonada && can('dam_olish') && (
        <div className="alert info" style={{ marginTop: 14, display: 'block' }}>
          <b>
            {y.holat_turi === 'dam_olish'
              ? `${ROL_NOM[y.roli]} hozir dam olmoqda`
              : qarovchi ? 'Qarovchi hozir yotibdi'
              : `Bemor hozir davolanmoqda${y.kurs_raqam > 1 ? ` — ${y.kurs_raqam}-kurs` : ''}`}
          </b>
          <p className="muted" style={{ margin: '4px 0 10px' }}>
            {y.holat_turi === 'dam_olish'
              ? <>Dam olish kunlik narx boʻyicha hisoblanmoqda
                  {y.davr_boshi && <> — {sana(y.davr_boshi)} dan</>}
                  {y.dam_tugash && <>, rejada {sana(y.dam_tugash)} gacha</>}.</>
              : qarovchi ? 'Qarovchini shu xonada dam olishga oʻtkazish mumkin — narx kunlik (xona turiga qarab) hisoblanadi.'
              : 'Davolanishni toʻxtatib, shu xonada dam olishga oʻtkazish mumkin — narx kunlik (xona turiga qarab) hisoblanadi.'}
          </p>

          {y.reja_dam && y.holat_turi !== 'dam_olish' && (
            <div className={`alert ${y.reja_dam <= bugun() ? 'err' : 'warn'}`} style={{ marginBottom: 10, display: 'block' }}>
              <b>Dam olish {sana(y.reja_dam)} dan rejalashtirilgan</b>
              <p className="muted" style={{ margin: '3px 0 8px' }}>
                {y.reja_dam <= bugun()
                  ? `Kuni keldi, lekin oʻtmadi${qarz > 0 ? ` — qarz bor (${som(qarz)}). Toʻlovni qabul qilib` : '. Pastdagi tugma bilan'}, dam olishga oʻtkazing.`
                  : 'Kuni kelganda oʻzi dam olishga oʻtadi. Oʻsha paytda qarz boʻlmasligi kerak.'}
              </p>
              <button className="btn sm" disabled={damBand}
                onClick={() => damniRejala(null)}>Rejani bekor qilish</button>
            </div>
          )}

          {damPanel === null && (y.holat_turi === 'dam_olish' ? (
            <div className="row" style={{ gap: 8, flexWrap: 'wrap' }}>
              {qolganKun > 0 && (
                <button className="btn pri sm" disabled={damBand}
                  onClick={() => panelOch('davom', qolganKun)}>
                  {qarovchi ? 'Dam olishni toʻxtatish' : 'Dam olishni toʻxtatib, kursni davom ettirish'} ({qolganKun} kun qolgan)
                </button>
              )}
              <button className={`btn sm${qolganKun > 0 ? '' : ' pri'}`} disabled={damBand}
                onClick={() => panelOch('kurs', kursKun || 10)}>
                {qarovchi ? 'Yangi muddat boshlash' : 'Keyingi kursni boshlash'}
              </button>
            </div>
          ) : (
            <button className="btn pri sm" disabled={damBand} onClick={() => {
              panelOch('dam')
              if (y.reja_dam) { setDamSana(y.reja_dam); setDamTugash(y.reja_dam_tugash || qoshKun(y.reja_dam, 2)) }
            }}>
              Dam olishga oʻtkazish
            </button>
          ))}

          {damPanel === null && y.holat_turi !== 'dam_olish' && (
            <DamKunlari y={y} ochiq={panel === 'dam' || panel === 'ayir' ? panel : null} setOchiq={setPanel} yangila={yangila} />
          )}

          {/* ---- DAM OLISHGA: qachondan va qachongacha ---- */}
          {damPanel === 'dam' && (
            <div className="tolov-forma">
              <div className="grid2">
                <div className="field">
                  <label htmlFor="dam-b">Dam olish qaysi kundan</label>
                  <input id="dam-b" type="date" value={damSana}
                    min={y.davr_boshi || undefined}
                    onChange={(e) => {
                      const x = e.target.value
                      setDamSana(x)
                      if (x && damTugash < x) setDamTugash(qoshKun(x, 2))
                    }} />
                  <div className="hint">
                    {damSana > bugun()
                      ? 'Kelajakdagi kun: shu kungacha davolanish davom etadi, kuni kelganda oʻzi dam olishga oʻtadi.'
                      : 'Shu kungacha davolanish hisoblanadi.'}
                  </div>
                </div>
                <div className="field">
                  <label htmlFor="dam-t">Qachongacha (reja)</label>
                  <input id="dam-t" type="date" value={damTugash} min={damSana}
                    onChange={(e) => setDamTugash(e.target.value)} />
                  <div className="row" style={{ gap: 6, marginTop: 6, flexWrap: 'wrap' }}>
                    {[2, 3, 5, 7].map((n) => (
                      <button key={n} className="btn sm"
                        onClick={() => setDamTugash(qoshKun(damSana, n - 1))}>
                        +{n} kun
                      </button>
                    ))}
                  </div>
                  <div className="hint">
                    Shu kuni bosh sahifada ogohlantirish chiqadi.
                  </div>
                </div>
              </div>
              <div className="row" style={{ gap: 8, marginTop: 10 }}>
                <button className="btn pri sm" disabled={damBand}
                  onClick={() => damSana > bugun() ? damniRejala(damSana)
                    : holatniOzgartir('dam_olish', { sana: damSana, tugash: damTugash })}>
                  {damBand ? '…' : damSana > bugun() ? 'Rejalashtirish' : 'Dam olishga oʻtkazish'}
                </button>
                <button className="btn sm" disabled={damBand}
                  onClick={() => setDamPanel(null)}>Bekor qilish</button>
              </div>
            </div>
          )}

          {/* ---- YANGI KURS yoki TOʻXTAGAN KURSNI DAVOM ETTIRISH ---- */}
          {(damPanel === 'kurs' || damPanel === 'davom') && (
            <div className="tolov-forma">
              <div className="grid2">
                <div className="field">
                  <label htmlFor="krs-b">
                    {damPanel === 'davom' ? 'Qaysi kundan davom etadi' : 'Qaysi kundan boshlanadi'}
                  </label>
                  <input id="krs-b" type="date" value={damSana} max={bugun()}
                    min={y.davr_boshi || undefined}
                    onChange={(e) => setDamSana(e.target.value)} />
                  <div className="hint">Shu kungacha dam olish hisoblanadi.</div>
                </div>
                <div className="field">
                  <label htmlFor="krs-r">Rejadagi chiqish sanasi</label>
                  <input id="krs-r" type="date" value={kursReja} min={qoshKun(damSana, 1)}
                    onChange={(e) => setKursReja(e.target.value)} />
                  <div className="row" style={{ gap: 6, marginTop: 6, flexWrap: 'wrap' }}>
                    {(damPanel === 'davom' ? [qolganKun] : [7, 10, 14]).map((n) => (
                      <button key={n} className="btn sm"
                        onClick={() => setKursReja(qoshKun(damSana, n))}>
                        +{n} kun
                      </button>
                    ))}
                  </div>
                </div>
              </div>
              <p className="muted" style={{ margin: '8px 0 0' }}>
                {damPanel === 'davom'
                  ? `Avvalgi ${qarovchi ? 'muddat' : 'kurs'} toʻxtagan joyidan davom etadi: qolgan ${qolganKun} kuni hisoblanadi, yangi narx yozilmaydi.`
                  : `${ROL_NOM[y.roli]} chiqarilmaydi — shu yozuvning oʻzida yangi ${qarovchi ? 'muddat' : `${keyingiKurs}-kurs`} boshlanadi va toʻliq narx yoziladi.`}
              </p>
              <div className="row" style={{ gap: 8, marginTop: 10 }}>
                <button className="btn pri sm" disabled={damBand}
                  onClick={() => damPanel === 'davom' ? kursniDavomEt()
                    : holatniOzgartir('davolanish', { sana: damSana, reja: kursReja })}>
                  {damBand ? '…' : damPanel === 'davom' ? 'Davom ettirish'
                    : qarovchi ? 'Yangi muddat boshlash' : `${keyingiKurs}-kursni boshlash`}
                </button>
                <button className="btn sm" disabled={damBand}
                  onClick={() => setDamPanel(null)}>Bekor qilish</button>
              </div>
            </div>
          )}
        </div>
      )}

      {faol && y.roli === 'bemor' && !y.hamroh_soni && can('royxat') && (
        qarovchigaAylantir ? (
          <div className="alert info" style={{ marginTop: 14, display: 'block' }}>
            <b>Bemor qarovchiga aylanadi</b>
            <p className="muted" style={{ margin: '4px 0 10px' }}>
              Hozirgacha davolangan kunlari hisobda qoʻshiladi, soʻng bugundan
              qarovchi tarifi bilan davom etadi.
            </p>
            <div className="row">
              <button className="btn sm" onClick={() => setQarovchigaAylantir(false)} disabled={band}>Bekor</button>
              <button className="btn pri sm" onClick={bemordanQarovchiga} disabled={band}>
                {band ? '…' : 'Tasdiqlash'}
              </button>
            </div>
          </div>
        ) : (
          <button className="btn block" style={{ marginTop: 14 }} onClick={() => setQarovchigaAylantir(true)}>
            Qarovchiga aylantirish
          </button>
        )
      )}

      {faol && !y.xonada && can('joylash') && (
        <button className="btn block" style={{ marginTop: 14 }} onClick={() => ochish('joylash')}>
          Xonaga joylashtirish
        </button>
      )}
      {faol && y.xonada && can('joylash') && (
        <button className="btn block" style={{ marginTop: 14 }} onClick={() => ochish('joylash')}>
          Xonani almashtirish
        </button>
      )}

      {can('pul') && faol && qarz > 0 && (
        <div className="alert warn" style={{ marginTop: 14 }}>
          <span>◇</span>
          <div>
            <b>Chiqarish yopiq — {som(qarz)} qarz bor.</b> Buxgalter toʻlovni qabul qilib chek
            beradi, chek qorovulga topshiriladi. Qarz nolga tushgach tugma ochiladi.
          </div>
        </div>
      )}

      {/* ---------- OLDINDAN TOʻLANGAN PUL BOR ----------
          Bu ogohlantirish emas — oldindan toʻlov normal holat.
          Faqat "bugun ketsa shuncha qaytadi" deb aytib turadi. */}
      {can('pul') && faol && qaytariladi > 0 && (
        <div className="alert info" style={{ marginTop: 14, display: 'block' }}>
          Bemor bugun ketsa <b>{som(qaytariladi)}</b> qaytariladi.

          {/* Tasdiq: bemor ketadi, puli hali qaytarilmagan */}
          {chiqarOchiq && can('chiqar') && (
            <div className="tolov-forma" style={{ marginTop: 12 }}>
              <b>Pul qaytarilmagan — baribir chiqarilsinmi?</b>
              <p className="muted" style={{ margin: '4px 0 0' }}>
                Chiqarish pulni qaytarmaydi. {som(qaytariladi)} “qaytarilishi kerak” boʻlib
                bemor kartasida qoladi, keyin ham qaytarsa boʻladi.
              </p>
              <div className="row" style={{ marginTop: 10 }}>
                <button className="btn sm" onClick={() => setChiqarOchiq(false)} disabled={band}>
                  Bekor
                </button>
                <span className="sp" />
                {can('tolov') && (
                  <button className="btn sm" onClick={qaytarishgaOt} disabled={band}>
                    Avval pulni qaytarish
                  </button>
                )}
                <button className="btn dan sm" onClick={() => chiqar(true)} disabled={band}>
                  {band ? '…' : 'Chiqarish'}
                </button>
              </div>
            </div>
          )}
        </div>
      )}

      {/* ---------- CHIQIB KETGAN, PUL HALI QAYTARILMAGAN ---------- */}
      {can('pul') && ortiqcha > 0 && (
        <div className="alert warn" style={{ marginTop: 14, display: 'block' }}>
          <b>Bemorga {som(ortiqcha)} qaytarilishi kerak.</b>
          <p className="muted" style={{ margin: '4px 0 0' }}>
            Yakuniy hisob {som(y.umumiy)}, toʻlangani {som(y.tolangan)} — farqi bemorniki.
          </p>
          {can('tolov') && (
            <div className="row" style={{ marginTop: 10 }}>
              <button className="btn pri sm" onClick={qaytarishgaOt}>
                Pulni qaytarish
              </button>
              {rol === 'super_admin' && !qaytarmasdan && (
                <button className="btn sm" onClick={() => setQaytarmasdan(true)}>
                  Qaytarmasdan yopish
                </button>
              )}
            </div>
          )}

          {/* Pul bemorga qaytarilmaydi — sababi yoziladi va hisob yopiladi */}
          {qaytarmasdan && rol === 'super_admin' && (
            <div className="tolov-forma" style={{ marginTop: 12 }}>
              <div className="field">
                <label htmlFor="qsab2">Nega qaytarilmaydi?</label>
                <input id="qsab2" value={sabab} onChange={(e) => setSabab(e.target.value)}
                  placeholder="masalan: bemor qaytarib olishdan bosh tortdi" disabled={band} />
                <div className="hint">
                  {som(ortiqcha)} xizmat hisobiga oʻtkaziladi — kassadan pul chiqmaydi,
                  sabab bemor yozuvida qoladi. Bemor allaqachon chiqarilgan, faqat
                  hisob yopiladi.
                </div>
              </div>
              <div className="row" style={{ marginTop: 10 }}>
                <button className="btn sm" onClick={() => setQaytarmasdan(false)} disabled={band}>
                  Bekor
                </button>
                <span className="sp" />
                <button className="btn dan sm" onClick={hisobgaOtkaz} disabled={band}>
                  {band ? '…' : 'Hisobni yopish'}
                </button>
              </div>
            </div>
          )}
        </div>
      )}

      {/* ---------- XATO YOZUVNI OʻCHIRISH (faqat admin) ---------- */}
      {rol === 'super_admin' && (
        <div style={{ marginTop: 18 }}>
          <div className="bolim-bosh"><h4>Xatoni tuzatish</h4></div>

          {!ochirOchiq ? (
            <>
              <div className="muted" style={{ maxWidth: '64ch' }}>
                Bemor xato kiritilgan boʻlsa (ikki marta yozilgan, boshqa odam
                tanlangan) yozuvni oʻchirib tashlash mumkin.
              </div>
              <button className="btn dan sm" style={{ marginTop: 10 }}
                onClick={() => setOchirOchiq(true)} disabled={band}>
                Bemorni oʻchirish
              </button>
            </>
          ) : (
            <div className="tolov-forma">
              <div className="field">
                <label htmlFor="osab">Nega oʻchirilyapti?</label>
                <input id="osab" value={ochirSabab} disabled={band}
                  onChange={(e) => setOchirSabab(e.target.value)}
                  placeholder="masalan: ikki marta kiritilgan" />
                <div className="hint">
                  <b>Oʻchirish</b> — xavfsiz yoʻl: toʻlovi boʻlmasa yozuv butunlay
                  oʻchadi (qarovchi va farzandlari bilan), toʻlovi boʻlsa “bekor
                  qilindi” deb belgilanadi — koyka boʻshaydi, kassa hisoboti
                  oʻzgarmaydi. Bu holda sabab yozish shart.
                  <br />
                  <b>Butunlay oʻchirish</b> — bekor qilingan yozuvdan ham qutulish
                  kerak boʻlsa: toʻlovlari bilan birga bazadan yoʻqoladi va telefon
                  raqami boʻshaydi. Hisobot oʻzgaradi, shuning uchun alohida
                  tasdiq soʻraladi.
                </div>
              </div>
              <div className="row" style={{ marginTop: 10 }}>
                <button className="btn sm" disabled={band}
                  onClick={() => { setOchirOchiq(false); setOchirSabab(''); setButunlay(false) }}>
                  Bekor
                </button>
                <span className="sp" />
                {!butunlay && (
                  <button className="btn sm" disabled={band}
                    onClick={() => { setXato(''); setButunlay(true) }}>
                    Butunlay oʻchirish
                  </button>
                )}
                <button className="btn dan sm" onClick={ochir} disabled={band}>
                  {band ? '…' : 'Oʻchirish'}
                </button>
              </div>

              {/* Toʻlovlari bilan bazadan yoʻqotish — ikkinchi tasdiq */}
              {butunlay && (
                <div className="alert err" style={{ marginTop: 12, display: 'block' }}>
                  <b>Butunlay oʻchirilsinmi?</b>
                  <p className="muted" style={{ margin: '4px 0 10px' }}>
                    Yozuv qarovchi va farzandlari bilan, <b>qabul qilingan
                    toʻlovlari bilan birga</b> bazadan yoʻqoladi. Oʻsha
                    toʻlovlar kassa hisobotidan ham chiqadi — oʻsha kunning
                    tushumi kamayadi. Buni qaytarib boʻlmaydi.
                    <br />
                    Telefon raqami boʻshaydi: shu odamni yangidan yozish
                    mumkin boʻladi. Oʻchirilgan yozuvning toʻliq nusxasi
                    “oʻchirilganlar daftari”da saqlanib qoladi — kim, qachon
                    va nega oʻchirgani bilan.
                  </p>
                  <div className="row" style={{ gap: 8 }}>
                    <button className="btn sm" disabled={band}
                      onClick={() => setButunlay(false)}>Yoʻq, qaytaman</button>
                    <span className="sp" />
                    <button className="btn dan sm" onClick={butunlayOchir} disabled={band}>
                      {band ? '…' : 'Ha, butunlay oʻchirilsin'}
                    </button>
                  </div>
                </div>
              )}
            </div>
          )}
        </div>
      )}
      </>}
    </Modal>
  )
}

/* ============================================================
   HAMROH QO'SHISH — allaqachon yotgan (mavjud) bemorga keyinroq
   farzand yoki qarovchi biriktirish. bemor_joylashtir() ni
   p_asosiy = shu bemorning yotqizish_id bilan chaqiradi — bu
   backend allaqachon ro'yxatga olish paytida ham ishlatgan yo'l,
   shunchaki alohida forma yetishmayotgan edi.
   ============================================================ */
function HamrohQosh({ y, boshJoylar, boshRoli, yop, tugadi }) {
  const boshR = boshRoli || 'qarovchi'
  const [roli, setRoli] = useState(boshR)
  const [familiya, setFamiliya] = useState(y.familiya || '')
  const [ism, setIsm] = useState('')
  const [jins, setJins] = useState(boshR === 'qarovchi' ? 'ayol' : 'erkak')
  const [yosh, setYosh] = useState('')
  /* Fuqaroligi bemordan mustaqil — chet ellik bemorning qarovchisi
     oʻzbekistonlik boʻlishi (va aksincha) mumkin. Boshida bemor
     bilan bir xil. Chet el boʻlsa narxga qoʻshimcha qoʻshiladi. */
  const [chetEl, setChetEl] = useState(!!y.chet_el)
  const [koykaId, setKoykaId] = useState('')
  const [kirish, setKirish] = useState(bugun())
  const [rejaChiqish, setRejaChiqish] = useState(y.reja_chiqish || qoshKun(bugun(), 3))
  const [xato, setXato] = useState('')
  const [band, setBand] = useState(false)

  const joylar = useMemo(() => boshJoylar(jins), [boshJoylar, jins])

  const roliTanla = (r) => {
    setRoli(r)
    setJins(r === 'qarovchi' ? 'ayol' : 'erkak')
    setKoykaId('')
  }

  async function saqla() {
    if (!familiya.trim() || !ism.trim()) return setXato('Familiya va ismni kiriting.')
    if (!yosh || Number(yosh) <= 0) return setXato('Yoshni kiriting.')
    if (!koykaId) return setXato('Xonani tanlang.')
    if (rejaChiqish <= kirish) return setXato('Rejadagi chiqish sanasi kirish sanasidan keyin boʻlishi kerak.')

    setXato(''); setBand(true)
    const { error } = await amal.bemorJoylashtir({
      familiya: familiya.trim(), ism: ism.trim(), jins,
      telefon: y.telefon || '', yosh: Number(yosh), chet_el: chetEl,
      roli, koyka_id: Number(koykaId),
      kirish, reja_chiqish: rejaChiqish,
      oldindan: 0, asosiy: y.yotqizish_id, bemor_id: null
    })
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    tugadi(`${familiya.trim()} ${ism.trim()} — ${y.fish}ga ${ROL_NOM[roli].toLowerCase()} qilib biriktirildi.`)
  }

  return (
    <Modal sarlavha={`${y.fish}ga hamroh qoʻshish`} yop={yop} kenglik={520}
      amallar={<>
        <button className="btn" onClick={yop} disabled={band}>Bekor qilish</button>
        <button className="btn pri" onClick={saqla} disabled={band}>
          {band ? 'Saqlanmoqda…' : 'Qoʻshish'}
        </button>
      </>}>
      {xato && <div className="alert err" style={{ marginBottom: 14 }}><span>▲</span><div>{xato}</div></div>}

      <div className="field">
        <label>Kim boʻlib qoʻshiladi</label>
        <div className="seg">
          <button type="button" className={roli === 'qarovchi' ? 'on' : ''}
            onClick={() => roliTanla('qarovchi')}>Qarovchi</button>
          <button type="button" className={roli === 'farzand' ? 'on' : ''}
            onClick={() => roliTanla('farzand')}>Farzand</button>
        </div>
      </div>

      <div className="grid2">
        <div className="field">
          <label htmlFor="hqfam">Familiya</label>
          <input id="hqfam" value={familiya} onChange={(e) => setFamiliya(e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="hqism">Ism</label>
          <input id="hqism" value={ism} onChange={(e) => setIsm(e.target.value)} />
        </div>
        <div className="field">
          <label>Jinsi</label>
          <div className="seg">
            <button type="button" className={jins === 'erkak' ? 'on erkak' : ''}
              onClick={() => { setJins('erkak'); setKoykaId('') }}>Erkak</button>
            <button type="button" className={jins === 'ayol' ? 'on ayol' : ''}
              onClick={() => { setJins('ayol'); setKoykaId('') }}>Ayol</button>
          </div>
        </div>
        <div className="field">
          <label htmlFor="hqyosh">Yoshi</label>
          <input id="hqyosh" type="number" min="0" max="120" value={yosh}
            onChange={(e) => setYosh(e.target.value)} />
        </div>

        <div className="field">
          <label htmlFor="hqchet">Fuqaroligi</label>
          <select id="hqchet" value={chetEl ? '1' : '0'}
            onChange={(e) => setChetEl(e.target.value === '1')}>
            <option value="0">Oʻzbekiston</option>
            <option value="1">Chet el fuqarosi</option>
          </select>
          <div className="hint">Chet el boʻlsa narxga qoʻshimcha qoʻshiladi.</div>
        </div>

        <div className="field">
          <label htmlFor="hqkir">Kirish sanasi</label>
          <input id="hqkir" type="date" value={kirish} onChange={(e) => setKirish(e.target.value)} />
          <div className="hint">
            Haqiqatda ilgaridan birga boʻlgan boʻlsa — shu sanani orqaga qoʻying,
            hisob aynan shu kundan boshlanadi.
          </div>
        </div>
        <div className="field">
          <label htmlFor="hqrej">Rejadagi chiqish</label>
          <input id="hqrej" type="date" value={rejaChiqish} min={qoshKun(kirish, 1)}
            onChange={(e) => setRejaChiqish(e.target.value)} />
        </div>

        <div className="field full">
          <label htmlFor="hqkoyka">Xona va koyka</label>
          <select id="hqkoyka" value={koykaId} onChange={(e) => setKoykaId(e.target.value)}>
            <option value="">— koykani tanlang —</option>
            {joylar.map((g) => (
              <optgroup key={g.xona_id} label={`${g.xona}-xona · ${g.bolim}`}>
                {g.koykalar.map((k) => (
                  <option key={k.id} value={k.id}>{g.xona}-xona · {k.raqam}-koyka</option>
                ))}
              </optgroup>
            ))}
          </select>
          <div className="hint">
            {joylar.length === 0
              ? 'Bu jins uchun boʻsh joy yoʻq.'
              : `${y.fish} bilan bir xonada boʻlishi shart emas — istalgan boʻsh koyka tanlanadi.`}
          </div>
        </div>
      </div>
    </Modal>
  )
}

/* ============================================================
   TASHXIS — koʻrsatish va joyida tahrirlash
   ============================================================ */
/* ============================================================
   KELGAN VAQTI — sutka shu soatdan sanaladi (36_sutka_hisobi.sql).
   Tizim yangilanishidan oldin yozilgan bemorlarda soat 00:00 turadi
   (hisob kalendar kuni bilan bir xil boʻlsin deb). Haqiqiy kelgan
   soatini shu yerdan qoʻysa, sutka toʻgʻri sanaladi — masalan
   7-kuni ertalab chiqsa 7-sutka hisoblanmaydi.
   Baza faqat birinchi bosqichda ruxsat beradi (dam olish, yangi
   kurs yoki xona almashgandan keyin — yoʻq).
   ============================================================ */
function KelganVaqti({ y, can, faol, yangila }) {
  const soat = y.kirish_vaqt ? String(y.kirish_vaqt).slice(0, 5) : ''
  const [tahrir, setTahrir] = useState(false)
  const [kun, setKun] = useState(y.kirish_sana || '')
  const [vaqt, setVaqt] = useState(soat && soat !== '00:00' ? soat : '')
  const [band, setBand] = useState(false)
  const [xato, setXato] = useState('')

  const mumkin = faol && can('royxat') && !(Number(y.avvalgi_summa) > 0)

  async function saqla() {
    if (!kun || !vaqt) return setXato('Sana va soatni kiriting.')
    if (kun > bugun() || (kun === bugun() && vaqt > hozirSoat()))
      return setXato('Kelgan vaqti kelajakda boʻlishi mumkin emas.')
    setBand(true); setXato('')
    const { error } = await amal.kirishVaqti(y.yotqizish_id, `${kun}T${vaqt}:00+05:00`)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    setTahrir(false)
    if (yangila) yangila('Kelgan vaqti saqlandi — hisob shu soatdan sanaladi.')
  }

  if (!tahrir) {
    return (
      <span className="tashxis-satr">
        <span>
          {sana(y.kirish_sana)}
          {soat && soat !== '00:00' && <> · {soat}</>}
        </span>
        {mumkin && (
          <button className="matn" onClick={() => { setXato(''); setTahrir(true) }}>
            {soat && soat !== '00:00' ? 'soatini oʻzgartirish' : 'kelgan soatini qoʻyish'}
          </button>
        )}
      </span>
    )
  }

  return (
    <span className="tashxis-tahrir">
      <input type="date" value={kun} max={bugun()} onChange={(e) => setKun(e.target.value)} />
      <input type="time" value={vaqt} onChange={(e) => setVaqt(e.target.value)} autoFocus />
      <button className="btn sm pri" onClick={saqla} disabled={band}>
        {band ? '…' : 'Saqlash'}
      </button>
      <button className="btn sm" onClick={() => setTahrir(false)} disabled={band}>Bekor</button>
      {xato && <div className="hint" style={{ color: 'var(--full)' }}>{xato}</div>}
    </span>
  )
}

/* ---------- KETGAN SANANI TUZATISH (42_mijoz_talablari_2.sql) ----------
   Faqat Admin. Hisob yangi vaqt boʻyicha qayta sanaladi, sabab shart.
   Kim, qachon va nega oʻzgartirgani hammaga koʻrinib turadi. */
function KetganSana({ y, ochiq, yop, pul, yangila }) {
  const eski = useMemo(() => {
    const d = new Date(y.haqiqiy_chiqish_vaqt)
    const m = new Date(d.getTime() + 5 * 3600000).toISOString()   // Toshkent vaqti
    return { kun: m.slice(0, 10), soat: m.slice(11, 16) }
  }, [y.haqiqiy_chiqish_vaqt])
  const [tarix, setTarix] = useState([])
  const [kun, setKun] = useState(eski.kun)
  const [soat, setSoat] = useState(eski.soat)
  const [sabab, setSabab] = useState('')
  const [hisob, setHisob] = useState(null)
  /* 44: eski yozuvda oʻsha kunlarning narxi saqlanmagan boʻlsa baza
     hisobni oʻzi chiqarolmaydi — shunda Admin qoʻlda yozadi */
  const [qolda, setQolda] = useState(false)
  const [qhisob, setQhisob] = useState('')
  const [band, setBand] = useState(false)
  const [xato, setXato] = useState('')
  const vaqt = `${kun}T${soat}:00+05:00`
  const ozgardi = kun !== eski.kun || soat !== eski.soat

  useEffect(() => {
    let bekor = false
    db.chiqishTarixi(y.yotqizish_id).then(({ data }) => { if (!bekor) setTarix(data || []) })
    return () => { bekor = true }
  }, [y.yotqizish_id, y.haqiqiy_chiqish_vaqt])

  /* menyudan har ochilganda — hozirgi sana bilan boshlanadi */
  useEffect(() => {
    if (ochiq) { setKun(eski.kun); setSoat(eski.soat); setSabab(''); setXato('') }
  }, [ochiq]) // eslint-disable-line react-hooks/exhaustive-deps

  /* yangi hisobni saqlashdan OLDIN koʻrsatamiz */
  useEffect(() => {
    setHisob(null); setXato(''); setQolda(false); setQhisob('')
    if (!ochiq || !ozgardi || !kun || !soat) return
    let bekor = false
    const t = setTimeout(async () => {
      const { data, error } = await db.chiqishHisobi(y.yotqizish_id, vaqt)
      if (bekor) return
      if (error?.hint === 'qolda') setQolda(true)
      else if (error) setXato(xatoMatni(error))
      else setHisob((data || [])[0] || null)
    }, 300)
    return () => { bekor = true; clearTimeout(t) }
  }, [ochiq, vaqt]) // eslint-disable-line react-hooks/exhaustive-deps

  async function saqla() {
    if (!sabab.trim()) return setXato('Sababini yozing.')
    setXato(''); setBand(true)
    const { data, error } = await amal.chiqishTuzat(y.yotqizish_id, vaqt, sabab.trim(),
      qolda ? Number(qhisob) : null)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    const r = (data || [])[0]
    yop()
    yangila(`Ketgan sana tuzatildi. Hisob: ${som(r.eski_hisob)} → ${som(r.yangi_hisob)}.`
      + (Number(r.yangi_qarz) > 0 ? ` Qarz: ${som(r.yangi_qarz)}.` : '')
      + (Number(r.qaytariladi) > 0 ? ` Qaytariladi: ${som(r.qaytariladi)}.` : ''))
  }

  const yangiHisob = hisob ? Number(hisob.yangi_hisob)
    : qolda && qhisob !== '' && Number(qhisob) >= 0 ? chegirmali(y, Number(qhisob)) : null
  const farq = yangiHisob != null ? yangiHisob - Number(y.tolangan) : 0
  return (
    <>
      {ochiq && (
        <div className="tolov-forma">
          <div className="grid2">
            <div className="field">
              <label htmlFor="ks-k">Ketgan sanasi</label>
              <input id="ks-k" type="date" value={kun} max={bugun()} min={y.kirish_sana}
                onChange={(e) => setKun(e.target.value)} />
            </div>
            <div className="field">
              <label htmlFor="ks-s">Soati</label>
              <input id="ks-s" type="time" value={soat} onChange={(e) => setSoat(e.target.value)} />
            </div>
          </div>
          <div className="field" style={{ marginTop: 10 }}>
            <label htmlFor="ks-i">Nega oʻzgartirilyapti (shart)</label>
            <input id="ks-i" value={sabab} onChange={(e) => setSabab(e.target.value)}
              placeholder="masalan: chiqarish bir kun kech bosilgan" />
          </div>
          {qolda && (
            <div className="field" style={{ marginTop: 10 }}>
              <label htmlFor="ks-h">Yangi hisob (qoʻlda)</label>
              <input id="ks-h" type="number" min="0" value={qhisob}
                onChange={(e) => setQhisob(e.target.value)} placeholder="0" />
              <div className="hint">
                Bu sana uchun hisobni dastur oʻzi chiqarolmaydi: oʻsha kunlarning narxi
                saqlanmagan yoki hisob qoʻlda tuzatilgan. Umumiy summani oʻzingiz yozing
                {y.chegirma_turi ? ' (chegirmasiz, toʻliq — chegirmani dastur ayiradi)' : ''}.
              </div>
            </div>
          )}
          {yangiHisob != null && (
            <div className="hint">
              Hisob: {som(y.umumiy)} → <b>{som(yangiHisob)}</b>.{' '}
              {farq > 0 ? `Bemorda ${som(farq)} qarz chiqadi.`
                : farq < 0 ? `Bemorga ${som(-farq)} qaytarilishi kerak boʻladi.`
                : 'Qarz ham, qaytarish ham yoʻq.'}
            </div>
          )}
          {xato && <div className="hint" style={{ color: 'var(--full)' }}>{xato}</div>}
          <div className="row" style={{ marginTop: 10 }}>
            <button className="btn pri sm" onClick={saqla} disabled={band || yangiHisob == null}>
              {band ? '…' : 'Saqlash'}
            </button>
            <button className="btn sm" onClick={yop} disabled={band}>Bekor</button>
          </div>
        </div>
      )}
      {tarix.map((t) => (
        <div className="hint" key={t.id}>
          Tuzatilgan: {kunVaqt(t.eski_vaqt)} → {kunVaqt(t.yangi_vaqt)}
          {pul && <>, hisob {som(t.eski_hisob)} → {som(t.yangi_hisob)}</>}.
          Sabab: {t.sabab}. {t.kim}, {kunVaqt(t.vaqt)}
        </div>
      ))}
    </>
  )
}

/* ============================================================
   BUGUNGI YOKI OʻTIB KETGAN DAM OLISH KUNLARI
   (40_mijoz_talablari.sql, bugun — 44_qaytarish_va_sana.sql)
   Dastur davolanish deb hisoblagan, aslida bemor dam olgan kun.
   Kurs davom etaveradi: oʻsha kun davolanishdan chiqib, kunlik
   dam olish narxiga oʻtadi.
   ============================================================ */
function DamKunlari({ y, ochiq, setOchiq, yangila }) {
  const [royxat, setRoyxat] = useState([])
  /* 45: ayrilgan kun puli. id → { puli, qaytarilgan } */
  const [pullar, setPullar] = useState({})
  const [qayt, setQayt] = useState(null)      // qaytarish formasi: { id, sana, puli, summa, usuli }
  /* ochiq — "Amallar" menyusidan: null | 'dam' — dam olgan kun |
     'ayir' — kun hisobdan ayiriladi (42) */
  const formaJoyi = useRef(null)
  const [sabab, setSabab] = useState('')
  const [kun, setKun] = useState(bugun())
  const [band, setBand] = useState(false)
  const [xato, setXato] = useState('')

  const yukla = useCallback(async () => {
    const [{ data }, m] = await Promise.all([
      db.damKunlari(y.yotqizish_id), db.minusKunlar(y.yotqizish_id)
    ])
    const p = {}
    ;(m.data || []).forEach((r) => {
      p[r.id] = { puli: Number(r.puli) || 0, qaytarilgan: Number(r.qaytarilgan) || 0 }
    })
    setRoyxat(data || []); setPullar(p)
    return { kunlar: data || [], p }
  }, [y.yotqizish_id])
  useEffect(() => { yukla() }, [yukla])

  async function bajar(sorov, xabar) {
    setXato(''); setBand(true)
    const { data, error } = await sorov
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    setOchiq(null); setSabab(''); setQayt(null)
    const yangi = await yukla()
    if (yangila) yangila(typeof xabar === 'function' ? xabar((data || [])[0], yangi) : xabar)
  }

  useEffect(() => {
    if (!ochiq) return
    setXato(''); setKun(bugun()); setSabab(''); setQayt(null)
    formaJoyi.current?.scrollIntoView({ block: 'center' })
  }, [ochiq])

  const qaytOch = (d, puli) => {
    setXato(''); setOchiq(null)
    setQayt({ id: d.id, sana: d.sana, puli, summa: String(puli), usuli: 'naqd' })
  }

  /* Kun ayrildi — puli boʻlsa qaytarish formasi darhol ochiladi */
  const ayirildi = (r, { kunlar, p }) => {
    const d = kunlar.find((x) => x.sana === kun)
    const puli = (d && p[d.id]?.puli) || 0
    const bosh = `${sana(kun)} hisobdan ayirildi. `
    if (Number(r?.yangi_hisob) === Number(y.umumiy))
      return bosh + (y.chegirma_turi === 'bepul' ? 'Bemor bepul davolanadi — hisob oʻzgarmadi.'
        : 'Hisob oʻzgarmadi: bemor toʻliq kursni allaqachon yotib boʻlgan.')
    if (puli > 0) { qaytOch(d, puli); return bosh + `Mijozga ${som(puli)} qaytariladi.` }
    return bosh + `Yangi hisob: ${som(r?.yangi_hisob)}. Ortiqcha toʻlangan puli yoʻq — qaytarilmaydi.`
  }

  async function pulQaytar() {
    const s = Number(qayt.summa) || 0
    if (!(s > 0) || s > qayt.puli) return setXato(`Bu kun uchun koʻpi bilan ${som(qayt.puli)} qaytariladi.`)
    setXato(''); setBand(true)
    const { data, error } = await amal.minusKunQaytar(qayt.id, qayt.usuli, s)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    const r = (data || [])[0]
    const kunMatni = sana(qayt.sana)
    setQayt(null)
    await yukla()
    /* Tilxat darhol printerga — mijoz imzo chekib pulni oladi */
    const ch = r?.tolov_id ? await chekBos(r.tolov_id) : ''
    if (ch) setXato(ch)
    if (yangila) yangila(`${kunMatni} kuni uchun ${som(s)} qaytarildi. Tilxat ${r?.chek_raqam || ''}.`)
  }

  return (
    <div ref={formaJoyi} style={royxat.length || ochiq || xato ? { marginTop: 10 } : undefined}>
      {royxat.map((d) => (
        <div className="row" key={d.id} style={{ marginBottom: 6 }}>
          <span>{sana(d.sana)} — {Number(d.narx) > 0 ? `dam olgan, ${som(d.narx)}`
            : `hisobdan ayirilgan${d.sabab ? ` (${d.sabab})` : ''}`}</span>
          {pullar[d.id]?.qaytarilgan > 0 &&
            <span className="pill free num">Puli qaytarilgan: {som(pullar[d.id].qaytarilgan)}</span>}
          {pullar[d.id]?.puli > 0 && qayt?.id !== d.id && (
            <button className="matn" disabled={band} onClick={() => qaytOch(d, pullar[d.id].puli)}>
              pulini qaytarish ({som(pullar[d.id].puli)})
            </button>
          )}
          <button className="matn" disabled={band}
            onClick={() => bajar(amal.damKunBekor(d.id), `${sana(d.sana)} — belgi olindi, hisob yana shu kunga oshdi.`
              + (pullar[d.id]?.qaytarilgan > 0
                ? ` Diqqat: bu kun uchun ${som(pullar[d.id].qaytarilgan)} qaytarilgan edi — qarz chiqsa, mijozdan qayta olinadi.`
                : ''))}>
            bekor qilish
          </button>
        </div>
      ))}
      {qayt && (
        <div className="tolov-forma" style={{ marginBottom: 10 }}>
          <b>{sana(qayt.sana)} — ayrilgan kun pulini qaytarish</b>
          <div className="grid2" style={{ marginTop: 10 }}>
            <div className="field">
              <label htmlFor="mk-s">Mijozga qaytariladi</label>
              <input id="mk-s" type="number" min="1" max={qayt.puli} value={qayt.summa}
                onChange={(e) => setQayt((q) => ({ ...q, summa: e.target.value }))} />
              <div className="hint">Bir kunlik narx boʻyicha: {som(qayt.puli)}</div>
            </div>
            <div className="field">
              <label htmlFor="mk-u">Qanday qaytarildi</label>
              <select id="mk-u" value={qayt.usuli}
                onChange={(e) => setQayt((q) => ({ ...q, usuli: e.target.value }))}>
                <option value="naqd">Naqd</option>
                <option value="karta">Plastik karta</option>
                <option value="otkazma">Oʻtkazma</option>
              </select>
            </div>
          </div>
          <div className="row" style={{ marginTop: 10 }}>
            <button className="btn sm" disabled={band} onClick={() => setQayt(null)}>Keyinroq</button>
            <span className="sp" />
            <button className="btn pri sm" disabled={band} onClick={pulQaytar}>
              {band ? '…' : 'Pulni berish va tilxat chiqarish'}
            </button>
          </div>
        </div>
      )}
      {!qayt && ochiq && (
        <div className="tolov-forma">
          <div className="field">
            <label htmlFor="dk">{ochiq === 'ayir' ? 'Qaysi kun hisobdan ayiriladi' : 'Qaysi kuni dam olgan'}</label>
            <input id="dk" type="date" value={kun} min={y.kirish_sana} max={bugun()}
              onChange={(e) => setKun(e.target.value)} />
            <div className="hint">
              Bugun yoki oʻtgan kunlardan biri.{' '}
              {ochiq === 'ayir'
                ? 'Shu kun uchun pul olinmaydi, oldindan toʻlangan boʻlsa — puli mijozga qaytariladi. Kurs davom etadi, qolgan kunlari kamaymaydi.'
                : 'Shu kun davolanish hisobidan chiqadi va kunlik dam olish narxida hisoblanadi. Kurs davom etadi, qolgan kunlari kamaymaydi.'}
            </div>
          </div>
          {ochiq === 'ayir' && (
            <div className="field" style={{ marginTop: 10 }}>
              <label htmlFor="dk-s">Sababi (shart)</label>
              <input id="dk-s" value={sabab} onChange={(e) => setSabab(e.target.value)}
                placeholder="masalan: shu kuni muolaja olmagan" />
            </div>
          )}
          <div className="row">
            <button className="btn pri sm" disabled={band || !kun || (ochiq === 'ayir' && !sabab.trim())}
              onClick={() => ochiq === 'ayir'
                ? bajar(amal.kunAyir(y.yotqizish_id, kun, sabab.trim()), ayirildi)
                : bajar(amal.damKunBelgila(y.yotqizish_id, kun),
                    `${sana(kun)} — dam olish kuni deb belgilandi, hisob yangilandi.`)}>
              {band ? '…' : ochiq === 'ayir' ? 'Ayirish' : 'Belgilash'}
            </button>
            <button className="btn sm" disabled={band} onClick={() => setOchiq(null)}>Bekor</button>
          </div>
        </div>
      )}
      {xato && <div className="hint" style={{ color: 'var(--full)' }}>{xato}</div>}
    </div>
  )
}

function Tashxis({ y, can, yangila }) {
  const [tahrir, setTahrir] = useState(false)
  const [matn, setMatn] = useState(y.tashxis || '')
  const [band, setBand] = useState(false)
  const [xato, setXato] = useState('')
  const [joriy, setJoriy] = useState(y.tashxis || '')

  async function saqla() {
    setBand(true); setXato('')
    const { data, error } = await amal.tashxisYoz(y.yotqizish_id, matn.trim())
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    setJoriy(data || '')
    setTahrir(false)
    if (yangila) yangila('Tashxis saqlandi.')
  }

  if (!tahrir) {
    return (
      <span className="tashxis-satr">
        {joriy
          ? <span>{joriy}</span>
          : <span className="muted">kiritilmagan</span>}
        {can('royxat') && (
          <button className="matn" onClick={() => { setMatn(joriy); setTahrir(true) }}>
            {joriy ? 'oʻzgartirish' : 'qoʻshish'}
          </button>
        )}
      </span>
    )
  }

  return (
    <span className="tashxis-tahrir">
      <input value={matn} onChange={(e) => setMatn(e.target.value)}
        placeholder="Bel ogʻrigʻi, osteoxondroz" autoFocus
        onKeyDown={(e) => { if (e.key === 'Enter') saqla() }} />
      <button className="btn sm pri" onClick={saqla} disabled={band}>
        {band ? '…' : 'Saqlash'}
      </button>
      <button className="btn sm" onClick={() => setTahrir(false)} disabled={band}>Bekor</button>
      {xato && <div className="hint" style={{ color: 'var(--full)' }}>{xato}</div>}
    </span>
  )
}

/* ============================================================
   KARTA OLISH — kasallik varaqasining koʻrinishi va chop etish
   ============================================================ */
function KartaTab({ y, tomon, setTomon, chop }) {
  const src = useMemo(
    () => '<!doctype html><html lang="uz"><head><meta charset="utf-8"><style>' +
          kartaCss + '</style></head><body>' + kartaHtml(y, tomon) + '</body></html>',
    [y, tomon])

  const joriy = TOMONLAR.find((t) => t.k === tomon) || TOMONLAR[0]

  return (
    <>
      <div className="alert info" style={{ marginBottom: 12, display: 'block' }}>
        <b>Bitta A4 varaq, yotiq holatda — qogʻozdagi kartaning aynan oʻzi.</b>
        <p className="muted" style={{ margin: '4px 0 0' }}>
          Varaq oʻrtasidan buklanadi, 4 ta bet chiqadi. Printerda qogʻoz
          yoʻnalishini <b>“Landscape / Yotiq”</b> qilib qoʻying va
          <b> masshtabni 100%</b> da qoldiring. Avval <b>tashqi varaqni</b>{' '}
          chiqaring, soʻng qogʻozni agʻdarib <b>ichki varaqni</b> chiqaring.
        </p>
      </div>

      <div className="tablar" style={{ margin: '0 0 12px' }}>
        {TOMONLAR.map((t) => (
          <button key={t.k} className={'tab' + (t.k === tomon ? ' on' : '')}
            onClick={() => setTomon(t.k)}>
            {t.n}
          </button>
        ))}
      </div>

      <div className="karta-oldi-ram">
        <iframe className="karta-oldi" srcDoc={src}
          title={`Kasallik varaqasi — ${joriy.n}`} />
      </div>

      <div className="hint" style={{ marginTop: 8 }}>
        {joriy.tavsif}. Familiya, ism, telefon, xona raqami, kelgan sanasi va
        tashxis tizimdan toʻldiriladi; otasining ismi, manzil, tugʻilgan sanasi
        (т.й) va № qoʻlda yoziladi.{' '}
        <button className="matn" onClick={() => chop()}>
          Ikkala varaqni ketma-ket chiqarish
        </button>
      </div>
    </>
  )
}

/* ============================================================
   TO'LOV TARIXI — roʻyxat, chekni qayta chiqarish, yangi toʻlov
   ============================================================ */
const USUL_NOM = { naqd: 'Naqd', karta: 'Plastik karta', otkazma: 'Oʻtkazma' }

/* Usul adashib tanlangan boʻlsa — toʻlovning oʻzida tuzatiladi.
   Summa, sana va chek raqami oʻzgarmaydi, izohda iz qoladi. */
function UsulTuzat({ t, tugadi }) {
  const [ochiq, setOchiq] = useState(false)
  const [usuli, setUsuli] = useState(t.usuli)
  const [band, setBand] = useState(false)
  const [xato, setXato] = useState('')

  async function saqla() {
    setXato(''); setBand(true)
    const { error } = await amal.tolovUsulTuzat(t.tolov_id, usuli)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    setOchiq(false)
    tugadi(`${t.chek_raqam}: usul „${USUL_NOM[usuli]}“ga tuzatildi.`)
  }

  if (!ochiq) return (
    <button className="matn" onClick={() => { setXato(''); setUsuli(t.usuli); setOchiq(true) }}>
      usulini tuzatish
    </button>
  )
  return (
    <div className="row" style={{ marginTop: 6, gap: 6 }}>
      <select className="mini" value={usuli} aria-label="Toʻlov usuli"
        onChange={(e) => setUsuli(e.target.value)}>
        {Object.entries(USUL_NOM).map(([k, n]) => <option key={k} value={k}>{n}</option>)}
      </select>
      <button className="btn pri sm" onClick={saqla} disabled={band || usuli === t.usuli}>
        {band ? '…' : 'Saqlash'}
      </button>
      <button className="btn sm" onClick={() => setOchiq(false)} disabled={band}>Bekor</button>
      {xato && <div className="hint" style={{ color: 'var(--full)' }}>{xato}</div>}
    </div>
  )
}

function TolovTab({ y, can, kursKun, qaytarOch, yangila }) {
  const [royxat, setRoyxat] = useState(null)
  const [xato, setXato] = useState('')
  const [band, setBand] = useState(false)
  const [ochiq, setOchiq] = useState(false)
  /* Modal ochiq qolgani uchun pul raqamlarini shu yerda yangilab boramiz —
     aks holda toʻlovdan keyin eski qarz koʻrinib turaveradi. */
  const [pul, setPul] = useState({
    tolangan: Number(y.tolangan) || 0,
    qarz: Number(y.qarz) || 0
  })
  const qarz = pul.qarz
  /* Hisob (umumiy) qaytarishdan o'zgarmaydi — faqat to'langani kamayadi */
  const hisob = Number(y.umumiy) || 0
  const faol = y.holat === 'yotmoqda'
  /* Yotgan bemorda oldindan to'lov ortiqcha emas — u kursni yotib
     o'taydi. Farq — faqat tavsiya: qaytariladigan summani kassir
     o'zi yozadi, bemor chiqarilmaydi (44_qaytarish_va_sana.sql). */
  const farq = Math.max(0, pul.tolangan - hisob)
  const ortiqcha = faol ? 0 : farq
  const qaytariladi = faol ? farq : 0
  const [summa, setSumma] = useState(qarz > 0 ? String(qarz) : '')
  const [usuli, setUsuli] = useState('naqd')
  const [sarlavha, setSarlavha] = useState('')

  /* Qaytarish formasi */
  const [qochiq, setQochiq] = useState(!!qaytarOch)
  const [qsumma, setQsumma] = useState(farq > 0 ? String(farq) : '')
  const [qusuli, setQusuli] = useState('naqd')
  const [qizoh, setQizoh] = useState('')
  const qson = Number(String(qsumma).replace(/\s/g, '')) || 0
  const qoshimcha = Math.max(0, qson - farq)      // tavsiyadan qancha koʻp

  const yukla = useCallback(async () => {
    const { data, error } = await db.tolovlar({ yotqizish_id: y.yotqizish_id })
    if (error) { setXato(xatoMatni(error)); setRoyxat([]); return }
    setRoyxat(data || [])
  }, [y.yotqizish_id])

  useEffect(() => { yukla() }, [yukla])

  const chekChiqar = async (tolovId) => setXato(await chekBos(tolovId))

  async function qabulQil() {
    const s = Number(String(summa).replace(/\s/g, ''))
    if (!(s > 0)) return setXato('Toʻlov summasini kiriting.')
    setXato(''); setBand(true)
    const { data, error } = await amal.tolovQosh(y.yotqizish_id, s, usuli, sarlavha.trim() || null)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    const r = (data || [])[0]
    setOchiq(false); setSumma(''); setSarlavha('')
    setPul((p) => ({
      tolangan: p.tolangan + s,
      qarz: r ? Number(r.qolgan_qarz) || 0 : Math.max(0, p.qarz - s)
    }))
    await yukla()
    /* Chek darhol printerga ketadi — buxgalter uni qorovulga beradi */
    if (r?.tolov_id) await chekChiqar(r.tolov_id)
    yangila(r
      ? `Toʻlov qabul qilindi. ${r.chek_raqam} — qolgan qarz: ${som(r.qolgan_qarz)}.`
      : 'Toʻlov qabul qilindi.')
  }

  /* PULNI QAYTARISH
     Summani kassir yozadi, hisoblangani — tavsiya. Bazaga manfiy
     toʻlov tushadi: kassadagi pul kamayadi, tarixda koʻrinib turadi,
     bemorga esa imzo qoʻyadigan tilxat chiqariladi. Bemor chiqarilmaydi. */
  async function qaytar() {
    const s = qson
    if (!(s > 0)) return setXato('Qaytariladigan summani kiriting.')
    if (s > pul.tolangan) return setXato(`Bemor jami ${som(pul.tolangan)} toʻlagan — undan koʻp qaytarib boʻlmaydi.`)
    if (qoshimcha > 0 && !qizoh.trim()) return setXato('Hisoblangan summadan koʻp qaytarilyapti — sababini izohga yozing.')
    setXato(''); setBand(true)
    const { data, error } = await amal.tolovQaytar(y.yotqizish_id, s, qusuli, qizoh.trim() || null)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    const r = (data || [])[0]
    setQochiq(false); setQsumma(''); setQizoh('')
    setPul((p) => ({ tolangan: p.tolangan - s, qarz: Math.max(0, hisob - (p.tolangan - s)) }))
    await yukla()
    /* Tilxat darhol printerga — bemor imzo chekib pulni oladi */
    if (r?.tolov_id) await chekChiqar(r.tolov_id)
    yangila(r
      ? `${som(s)} qaytarildi. Tilxat ${r.chek_raqam}.`
      : `${som(s)} qaytarildi.`)
  }

  return (
    <>
      <dl className="dl">
        <dt>Kelgan</dt><dd>{sana(y.kirish_sana)}</dd>
        <dt>Reja boʻyicha</dt><dd>{sana(y.reja_chiqish)}</dd>
        {y.haqiqiy_chiqish && (<><dt>Chiqqan</dt><dd>{sana(y.haqiqiy_chiqish)}</dd></>)}
        <dt>{y.yarim_kun ? 'Yotgan kun' : 'Yotgan sutka'}</dt><dd className="num">{kunMatn(y)}</dd>
        <dt>Joyi</dt>
        <dd>{y.xonada ? `${y.xona}-xona · ${y.koyka}-koyka` : 'Joylashtirilmagan'}</dd>
      </dl>

      <div className="pul pul4">
        <div><span>Kurs boʻyicha</span><b className="num muted">{som(kursJami(y, kursKun))}</b></div>
        <div><span>Hisoblangan</span><b className="num">{som(y.umumiy)}</b></div>
        <div><span>Toʻlangan</span><b className="num" style={{ color: 'var(--free)' }}>{som(pul.tolangan)}</b></div>
        {ortiqcha > 0 ? (
          <div><span>Qaytariladi</span>
            <b className="num" style={{ color: 'var(--partial)' }}>{som(ortiqcha)}</b></div>
        ) : (
          <div><span>Qarz</span><b className="num" style={{ color: qarz > 0 ? 'var(--full)' : 'var(--ink-3)' }}>
            {som(qarz)}</b></div>
        )}
      </div>

      <ChegirmaSatr y={y} />

      {xato && <div className="alert err" style={{ margin: '12px 0' }}><span>▲</span><div>{xato}</div></div>}

      {/* ---------- OLDINDAN TO'LOV (bemor hali yotibdi) ---------- */}
      {qaytariladi > 0 && (
        <div className="alert info" style={{ margin: '12px 0', display: 'block' }}>
          Oldindan toʻlangan. Bemor bugun ketsa <b>{som(qaytariladi)}</b> qaytariladi.
        </div>
      )}

      {/* ---------- ORTIQCHA TO'LOVNI QAYTARISH (chiqib ketgan) ---------- */}
      {ortiqcha > 0 && (
        <div className="alert warn" style={{ margin: '12px 0', display: 'block' }}>
          <b>Bemorga {som(ortiqcha)} qaytarilishi kerak.</b>
          <p className="muted" style={{ margin: '4px 0 0' }}>
            Yakuniy hisob {som(y.umumiy)}, toʻlangani {som(pul.tolangan)} — farqi bemorniki.
          </p>
          {!can('tolov') && (
            <p className="muted" style={{ margin: '6px 0 0' }}>
              Pulni buxgalter qaytaradi.
            </p>
          )}
        </div>
      )}

      {can('tolov') && y.holat !== 'bekor' && pul.tolangan > 0 && (
        qochiq ? (
          <div className="tolov-forma">
            <div className="grid2">
              <div className="field">
                <label htmlFor="qs">Qaytariladigan summa</label>
                <input id="qs" type="number" min="1" max={pul.tolangan} value={qsumma}
                  onChange={(e) => setQsumma(e.target.value)} placeholder="0" />
                <div className="hint">
                  Hisob boʻyicha tavsiya: {som(farq)}
                  {farq > 0 && qson !== farq && <> ·{' '}
                    <button className="matn" onClick={() => setQsumma(String(farq))}>
                      shuni qoʻyish
                    </button></>}
                </div>
              </div>
              <div className="field">
                <label htmlFor="qu">Qanday qaytarildi</label>
                <select id="qu" value={qusuli} onChange={(e) => setQusuli(e.target.value)}>
                  <option value="naqd">Naqd</option>
                  <option value="karta">Plastik karta</option>
                  <option value="otkazma">Oʻtkazma</option>
                </select>
              </div>
            </div>
            <div className="field" style={{ marginTop: 10 }}>
              <label htmlFor="qi">{qoshimcha > 0 ? 'Izoh (shart)' : 'Izoh'}</label>
              <input id="qi" value={qizoh} onChange={(e) => setQizoh(e.target.value)}
                placeholder="masalan: 3 kun davolandi, 4 kun qarovchi boʻldi" />
            </div>
            {qoshimcha > 0 && qson <= pul.tolangan && (
              <div className="alert warn" style={{ marginTop: 10, display: 'block' }}>
                Hisoblangandan {som(qoshimcha)} koʻp — shu summa bemorga <b>qarz</b> boʻlib yoziladi
                {faol && ' va u toʻlanmaguncha bemor chiqarilmaydi'}.
              </div>
            )}
            <div className="row" style={{ marginTop: 10 }}>
              <button className="btn sm" onClick={() => setQochiq(false)} disabled={band}>Bekor</button>
              <span className="sp" />
              <button className="btn pri sm" onClick={qaytar} disabled={band}>
                {band ? 'Saqlanmoqda…' : 'Qaytarish va tilxat chiqarish'}
              </button>
            </div>
          </div>
        ) : (
          /* qaytarilishi shart pul boʻlsagina katta tugma; boshqa payt — "Amallar" da */
          ortiqcha > 0 && <button className="btn block pri" style={{ marginTop: 14 }}
            onClick={() => { setQsumma(String(farq)); setQochiq(true) }}>
            Pulni qaytarish — {som(ortiqcha)}
          </button>
        )
      )}

      {can('tolov') && !(y.chegirma_turi === 'bepul' && qarz === 0)
        && (faol || (y.holat === 'chiqdi' && qarz > 0)) && (
        ochiq ? (
          <div className="tolov-forma">
            <div className="grid2">
              <div className="field">
                <label htmlFor="ts">Summa</label>
                <input id="ts" type="number" min="1" value={summa}
                  onChange={(e) => setSumma(e.target.value)} placeholder="0" />
                {qarz > 0 && (
                  <div className="hint">
                    Qarz: {som(qarz)} ·{' '}
                    <button className="matn" onClick={() => setSumma(String(qarz))}>
                      toʻliq qarzni qoʻyish
                    </button>
                  </div>
                )}
              </div>
              <div className="field">
                <label htmlFor="tu">Usuli</label>
                <select id="tu" value={usuli} onChange={(e) => setUsuli(e.target.value)}>
                  <option value="naqd">Naqd</option>
                  <option value="karta">Plastik karta</option>
                  <option value="otkazma">Oʻtkazma</option>
                </select>
              </div>
            </div>
            <div className="field" style={{ marginTop: 10 }}>
              <label htmlFor="ti">Sarlavha (ixtiyoriy)</label>
              <input id="ti" value={sarlavha} maxLength={120}
                onChange={(e) => setSarlavha(e.target.value)}
                placeholder="masalan: 2-kurs uchun, qarovchi puli" />
              <div className="hint">Toʻlovlar roʻyxatida koʻrinadi, chekka chiqmaydi.</div>
            </div>
            <div className="row" style={{ marginTop: 10 }}>
              <button className="btn sm" onClick={() => setOchiq(false)} disabled={band}>Bekor</button>
              <span className="sp" />
              <button className="btn pri sm" onClick={qabulQil} disabled={band}>
                {band ? 'Saqlanmoqda…' : 'Qabul qilish va chek chiqarish'}
              </button>
            </div>
          </div>
        ) : (
          <button className="btn block" style={{ marginTop: 14 }} onClick={() => setOchiq(true)}>
            + Toʻlov qabul qilish
          </button>
        )
      )}

      <div className="bolim-bosh" style={{ marginTop: 18 }}><h4>Toʻlovlar</h4></div>

      {royxat === null ? (
        <div className="muted" style={{ padding: '10px 0' }}>Yuklanmoqda…</div>
      ) : royxat.length === 0 ? (
        <div className="bosh-yoq">
          <div className="nm">Hali toʻlov yoʻq</div>
          <div className="muted">Toʻlov qabul qilinganda chek shu yerda saqlanadi.</div>
        </div>
      ) : (
        <div className="chek-royxat">
          {royxat.map((t) => {
            /* Manfiy summa — bu qaytarilgan pul */
            const qayt = Number(t.summa) < 0
            return (
              <div className="chek-qator" key={t.tolov_id}>
                <div className="body">
                  <div className="nm" style={qayt ? { color: 'var(--partial)' } : undefined}>
                    {qayt ? `− ${som(Math.abs(Number(t.summa)))}` : som(t.summa)}
                    {qayt && <span className="pill partial" style={{ marginLeft: 8 }}>Qaytarildi</span>}
                  </div>
                  <div className="sb">
                    {t.chek_raqam} · {USUL_NOM[t.usuli] || t.usuli} · {kunVaqt(t.vaqt)}
                  </div>
                  {t.izoh && <div className="bog">{t.izoh}</div>}
                  <div className="sb bog">
                    {qayt ? 'Qaytardi' : 'Kassir'}: {t.kassir}
                  </div>
                  {can('tolov') && (
                    <UsulTuzat t={t} tugadi={async (m) => { await yukla(); yangila(m) }} />
                  )}
                </div>
                <button className="btn sm" onClick={() => chekChiqar(t.tolov_id)}>
                  {qayt ? 'Tilxat' : 'Chek'}
                </button>
              </div>
            )
          })}
        </div>
      )}
    </>
  )
}

/* ============================================================
   JOYLASHTIRISH
   ============================================================ */
function Joylashtirish({ y, boshJoylar, yop, tugadi }) {
  const [koyka, setKoyka] = useState('')
  const [xato, setXato] = useState('')
  const [band, setBand] = useState(false)
  const joylar = useMemo(() => boshJoylar(y.jins), [boshJoylar, y.jins])

  async function saqla() {
    if (!koyka) return setXato('Koykani tanlang.')
    setXato(''); setBand(true)
    const { error } = await amal.koykaBiriktir(y.yotqizish_id, Number(koyka))
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    tugadi(`${y.fish} joylashtirildi.`)
  }

  return (
    <Modal sarlavha="Xonaga joylashtirish" yop={yop} kenglik={480}
      amallar={<>
        <button className="btn" onClick={yop} disabled={band}>Orqaga</button>
        <button className="btn pri" onClick={saqla} disabled={band || !koyka}>Joylashtirish</button>
      </>}>
      <div className="karta-bosh">
        <div>
          <h3>{y.fish}{y.otasining_ismi && <> {y.otasining_ismi}</>}</h3>
          <div className="muted">{y.jins === 'erkak' ? 'Erkak' : 'Ayol'} · {y.yosh} yosh</div>
        </div>
      </div>
      {xato && <div className="alert err" style={{ marginBottom: 12 }}><span>▲</span><div>{xato}</div></div>}

      <div className="field">
        <label htmlFor="jk">Boʻsh koykalar</label>
        <select id="jk" value={koyka} onChange={(e) => setKoyka(e.target.value)}>
          <option value="">— tanlang —</option>
          {joylar.map((g) => (
            <optgroup key={g.xona_id} label={`${g.xona}-xona · ${g.bolim}`}>
              {g.koykalar.map((k) => (
                <option key={k.id} value={k.id}>{g.xona}-xona · {k.raqam}-koyka</option>
              ))}
            </optgroup>
          ))}
        </select>
        <div className="hint">
          {joylar.length === 0
            ? 'Mos boʻsh joy yoʻq. Xona qoʻshing yoki boshqa bemorni chiqaring.'
            : 'Jinsi mos kelmaydigan xonalar roʻyxatga umuman kirmaydi.'}
        </div>
        {/* 37_xona_imtiyoz_yosh.sql: boshqa turdagi xonaga oʻtganda */}
        {y.xonada && joylar.length > 0 && (
          <div className="hint" style={{ marginTop: 6 }}>
            Boshqa turdagi xonaga (masalan Standartdan Premiumga) oʻtkazilsa:
            eski xonada yotilgan sutkalar eski narxda qoladi, qarzi boʻlsa u ham
            saqlanadi; bugungi sutkadan (bemor kelgan soatdan) yangi xona narxi
            ishlaydi. Kurs yangidan boshlanmaydi — qolgan kunlari hisoblanadi.
          </div>
        )}
      </div>
    </Modal>
  )
}

/* ============================================================
   MUDDATNI OʻZGARTIRISH (uzaytirish ham, qisqartirish ham)
   ============================================================ */
function Uzaytirish({ y, kursKun, yop, tugadi }) {
  const joriy = y.reja_chiqish
  /* eng kami: bugun, bugun kelgan boʻlsa — ertaga */
  const eng = y.kirish_sana >= bugun() ? qoshKun(y.kirish_sana, 1) : bugun()
  const [yangi, setYangi] = useState(joriy > eng ? joriy : eng)
  const sur = (n) => setYangi((s) => { const x = qoshKun(s, n); return x < eng ? eng : x })
  const [xato, setXato] = useState('')
  const [band, setBand] = useState(false)

  async function saqla() {
    if (!yangi) return setXato('Sanani tanlang.')
    if (yangi <= y.kirish_sana) return setXato('Sana kirish sanasidan keyin boʻlishi kerak.')
    setXato(''); setBand(true)
    const { data, error } = await amal.muddatUzaytir(y.yotqizish_id, yangi)
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    const ogoh = (data || []).map((r) => r.ogohlantirish).filter(Boolean)
    tugadi(ogoh.length ? ogoh[0] : `${y.fish} muddati ${sana(yangi)} gacha ${yangi < joriy ? 'qisqartirildi' : 'uzaytirildi'}.`)
  }

  return (
    <Modal sarlavha="Muddatni oʻzgartirish" yop={yop} kenglik={460}
      amallar={<>
        <button className="btn" onClick={yop} disabled={band}>Orqaga</button>
        <button className="btn pri" onClick={saqla} disabled={band || !yangi || yangi === joriy}>Tasdiqlash</button>
      </>}>
      <div className="karta-bosh">
        <div>
          <h3>{y.fish}{y.otasining_ismi && <> {y.otasining_ismi}</>}</h3>
          <div className="muted">Joriy reja: {sana(y.reja_chiqish)}</div>
        </div>
      </div>
      {xato && <div className="alert err" style={{ marginBottom: 12 }}><span>▲</span><div>{xato}</div></div>}

      <div className="field">
        <label htmlFor="yn">Yangi chiqish sanasi</label>
        <input id="yn" type="date" value={yangi} min={eng} onChange={(e) => setYangi(e.target.value)} />
      </div>
      <div className="row">
        {[-3, -1, 1, 3, 5, kursKun].map((n) => (
          <button key={n} className="btn sm" disabled={n < 0 && yangi <= eng}
            onClick={() => sur(n)}>{n < 0 ? `−${-n}` : `+${n}`} kun</button>
        ))}
      </div>
      <div className="hint" style={{ marginTop: 10 }}>
        Bu faqat rejadagi chiqish sanasi — ovqat hisobi va eslatmalar shunga qaraydi.
        Bemorning puli oʻzgarmaydi: u haqiqatda yotgan kunlari boʻyicha hisoblanadi.
      </div>
    </Modal>
  )
}

/* ============================================================
   BEMOR MA'LUMOTLARINI TAHRIRLASH
   (ism-familiya, tugʻilgan yil, manzil — 40_mijoz_talablari.sql)
   ============================================================ */
function MalumotTahrir({ y, yop, tugadi }) {
  const [v, setV] = useState({
    familiya: y.familiya || '', ism: y.ism || '',
    otasining_ismi: y.otasining_ismi || '',
    tugilgan_sana: y.tugilgan_sana || '',
    tugilgan_yil: String(y.tugilgan_sana || y.tugilgan_yil || '').slice(0, 4),
    chet_el: !!y.chet_el,
    davlat: y.chet_el ? (y.fuqaroligi || '') : '',
    viloyat: y.viloyat || '', tuman: y.tuman || '',
    mahalla: y.mahalla || '', kocha: y.kocha || '',
    uy_raqami: y.uy_raqami || '', kvartira: y.kvartira || ''
  })
  const [xato, setXato] = useState('')
  const [band, setBand] = useState(false)
  const set = (k, x) => setV((s) => ({ ...s, [k]: x }))

  async function saqla() {
    if (!v.familiya.trim() || !v.ism.trim()) return setXato('Familiya va ismni kiriting.')
    if (v.tugilgan_yil && !yilTogri(v.tugilgan_yil)) return setXato('Tugʻilgan yilni toʻliq yozing, masalan 1966.')
    setXato(''); setBand(true)
    const { error } = await amal.bemorTahrir(y.yotqizish_id, {
      familiya: v.familiya.trim(), ism: v.ism.trim(),
      otasining_ismi: v.otasining_ismi.trim(),
      tugilgan_sana: v.tugilgan_sana || null, tugilgan_yil: v.tugilgan_yil,
      viloyat: v.viloyat.trim(), tuman: v.tuman.trim(),
      mahalla: v.mahalla.trim(), kocha: v.kocha.trim(),
      uy_raqami: v.uy_raqami.trim(), kvartira: v.kvartira.trim(),
      fuqaroligi: v.chet_el ? v.davlat.trim() : ''
    })
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    tugadi(`${v.familiya.trim()} ${v.ism.trim()} maʼlumotlari saqlandi.`)
  }

  return (
    <Modal sarlavha={`${y.fish} — maʼlumotlarini tahrirlash`} yop={yop} kenglik={480}
      amallar={<>
        <button className="btn" onClick={yop} disabled={band}>Bekor</button>
        <button className="btn pri" onClick={saqla} disabled={band}>{band ? '…' : 'Saqlash'}</button>
      </>}>
      {xato && <div className="alert err" style={{ marginBottom: 12 }}><span>▲</span><div>{xato}</div></div>}
      <div className="hint" style={{ marginBottom: 12 }}>
        Familiya va ism shart, qolgani ixtiyoriy. Narx va toʻlovlar oʻzgarmaydi.
      </div>

      <div className="grid2">
        <div className="field">
          <label htmlFor="mt-fam">Familiya</label>
          <input id="mt-fam" value={v.familiya} onChange={(e) => set('familiya', e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="mt-ism">Ism</label>
          <input id="mt-ism" value={v.ism} onChange={(e) => set('ism', e.target.value)} />
        </div>

        <div className="field full">
          <label htmlFor="mt-chet">Fuqaroligi</label>
          <select id="mt-chet" value={v.chet_el ? '1' : '0'}
            onChange={(e) => {
              const chet = e.target.value === '1'
              /* boshqa davlatning viloyati qolib ketmasin; asl holiga qaytsa — oʻzi qaytadi */
              const asl = chet === !!y.chet_el
              setV((p) => ({ ...p, chet_el: chet,
                davlat: (chet && y.chet_el && y.fuqaroligi) || '',
                viloyat: (asl && y.viloyat) || '', tuman: (asl && y.tuman) || '' }))
            }}>
            <option value="0">Oʻzbekiston</option>
            <option value="1">Chet el fuqarosi</option>
          </select>
        </div>

        <div className="field">
          <label htmlFor="mt-otasi">Otasining ismi</label>
          <input id="mt-otasi" value={v.otasining_ismi}
            onChange={(e) => set('otasining_ismi', e.target.value)} placeholder="Baxtiyorovich" />
        </div>
        <div className="field">
          <label htmlFor="mt-tugyil">Tugʻilgan yili</label>
          <input id="mt-tugyil" type="number" min="1900" max={new Date().getFullYear()}
            value={v.tugilgan_yil} placeholder="1966"
            onChange={(e) => {
              const yil = e.target.value
              setV((p) => ({ ...p, tugilgan_yil: yil,
                tugilgan_sana: p.tugilgan_sana.slice(0, 4) === yil ? p.tugilgan_sana : '' }))
            }} />
        </div>
        <div className="field">
          <label htmlFor="mt-tugsana">Tugʻilgan sanasi (aniq boʻlsa)</label>
          <input id="mt-tugsana" type="date" value={v.tugilgan_sana} max={bugun()}
            onChange={(e) => {
              const kun = e.target.value
              setV((p) => ({ ...p, tugilgan_sana: kun,
                tugilgan_yil: kun ? kun.slice(0, 4) : p.tugilgan_yil }))
            }} />
        </div>

        <Hudud id="mt" chet_el={v.chet_el} davlat={v.davlat} viloyat={v.viloyat} tuman={v.tuman}
          ozgar={(x) => setV((p) => ({ ...p, ...x }))} />

        <div className="field">
          <label htmlFor="mt-mfy">Mahalla</label>
          <input id="mt-mfy" value={v.mahalla} onChange={(e) => set('mahalla', e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="mt-koch">Koʻcha</label>
          <input id="mt-koch" value={v.kocha} onChange={(e) => set('kocha', e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="mt-uy">Uy raqami</label>
          <input id="mt-uy" value={v.uy_raqami} onChange={(e) => set('uy_raqami', e.target.value)} />
        </div>
        <div className="field">
          <label htmlFor="mt-kv">Kvartira</label>
          <input id="mt-kv" value={v.kvartira} onChange={(e) => set('kvartira', e.target.value)} />
        </div>
      </div>
    </Modal>
  )
}
