import { useEffect, useRef, useState } from 'react'
import { amal, xatoMatni } from '../lib/supabase'

/* ============================================================
   BEPUL DAVOLASH VA CHEGIRMA (46_bepul_va_chegirma.sql)
   Faqat Admin belgilaydi, sababi shart. Chegirma butun tashrif
   hisobidan ayriladi; hisobni baza sanaydi, bu yerdagi
   chegirmali() — faqat ekranda oldindan koʻrsatish uchun.
   ============================================================ */
const som = (n) => Math.round(Number(n) || 0).toLocaleString('ru-RU') + ' soʻm'

export const chegirmaNomi = (y) => y.chegirma_turi === 'bepul' ? 'Bepul'
  : y.chegirma_turi === 'foiz' ? `Chegirma ${String(Number(y.chegirma_qiymat)).replace('.', ',')}%`
  : y.chegirma_turi === 'summa' ? 'Chegirma' : ''

export function ChegirmaPill({ y }) {
  const n = chegirmaNomi(y)
  return n ? <span className="pill booked">{n}</span> : null
}

/* Toʻliq hisobdan toʻlanadigan summa — bazadagi chegirmali() bilan bir xil */
export function chegirmali(y, toliq) {
  const g = Number(toliq) || 0
  const asos = Math.max(0, g - (Number(y.chegirma_tegmaydi) || 0))
  const q = Number(y.chegirma_qiymat) || 0
  return y.chegirma_turi === 'bepul' ? g - asos
    : y.chegirma_turi === 'foiz' ? g - Math.round(asos * q / 100)
    : y.chegirma_turi === 'summa' ? g - Math.min(asos, Math.round(q)) : g
}

/* Kartadagi bitta satr: nima, qancha, nega, kim */
export function ChegirmaSatr({ y }) {
  if (!y.chegirma_turi) return null
  return (
    <div className="hint" style={{ marginTop: 8 }}>
      <b>{chegirmaNomi(y)}</b>: toʻliq hisob {som(y.toliq_hisob)}, chegirma {som(y.chegirma_puli)}.
      {' '}Sabab: {y.chegirma_sabab}. {y.chegirma_kim}
    </div>
  )
}

export function ChegirmaForma({ y, kursToliq, yop, yangila }) {
  const bor = !!y.chegirma_turi
  const [turi, setTuri] = useState(y.chegirma_turi || 'bepul')
  const [qiymat, setQiymat] = useState(bor && y.chegirma_qiymat != null ? String(Number(y.chegirma_qiymat)) : '')
  const [sabab, setSabab] = useState('')
  const [hamroh, setHamroh] = useState(false)
  const [band, setBand] = useState(false)
  const [xato, setXato] = useState('')
  const joy = useRef(null)
  useEffect(() => { joy.current?.scrollIntoView({ block: 'center' }) }, [])

  const q = Number(qiymat) || 0
  const togri = turi === 'bepul' || (turi === 'foiz' ? q > 0 && q < 100 : q > 0 && q < kursToliq)
  const yangiKurs = chegirmali({ chegirma_turi: turi, chegirma_qiymat: q }, kursToliq)
  const hozir = chegirmali({ chegirma_turi: turi, chegirma_qiymat: q }, y.toliq_hisob ?? y.umumiy)
  const qaytadi = Math.max(0, (Number(y.tolangan) || 0) - hozir)

  async function yubor(sorov, xabar) {
    if (!sabab.trim()) return setXato('Sababini yozing.')
    setXato(''); setBand(true)
    const { error } = await sorov()
    setBand(false)
    if (error) return setXato(xatoMatni(error))
    yop()
    yangila(xabar)
  }
  const saqla = () => yubor(
    () => amal.chegirmaBer(y.yotqizish_id, turi, turi === 'bepul' ? null : q, sabab.trim(),
      hamroh && turi !== 'summa'),
    turi === 'bepul' ? `${y.fish} bepul davolanadi.` : `${y.fish}: chegirma belgilandi.`)
  const olibTashla = () => yubor(
    () => amal.chegirmaBekor(y.yotqizish_id, sabab.trim()),
    `${y.fish}: chegirma olib tashlandi, hisob toʻliq narxda.`)

  return (
    <div className="tolov-forma" ref={joy}>
      <b>Bepul davolash yoki chegirma</b>
      <div className="chips" style={{ margin: '10px 0' }}>
        {[['bepul', 'Bepul davolash'], ['foiz', 'Chegirma, %'], ['summa', 'Chegirma, soʻm']].map(([k, n]) => (
          <button type="button" key={k} className={`chip${turi === k ? ' on' : ''}`} aria-pressed={turi === k}
            onClick={() => { setTuri(k); setQiymat(''); setXato('') }}>{n}</button>
        ))}
      </div>
      {turi !== 'bepul' && (
        <div className="field" style={{ marginBottom: 10 }}>
          <label htmlFor="ch-q">{turi === 'foiz' ? 'Necha foiz' : 'Necha soʻm'}</label>
          <input id="ch-q" type="number" min="1" max={turi === 'foiz' ? 99 : undefined} value={qiymat}
            onChange={(e) => setQiymat(e.target.value)} placeholder={turi === 'foiz' ? '20' : '500000'} />
        </div>
      )}
      <div className="field">
        <label htmlFor="ch-s">Sababi (shart)</label>
        <input id="ch-s" value={sabab} onChange={(e) => setSabab(e.target.value)}
          placeholder="masalan: kam taʼminlangan oila" />
      </div>
      {y.hamroh_soni > 0 && turi !== 'summa' && (
        <label className="row" style={{ gap: 8, marginTop: 10 }}>
          <input type="checkbox" checked={hamroh} onChange={(e) => setHamroh(e.target.checked)} />
          Hamrohlariga ham ({y.hamroh_soni} ta)
        </label>
      )}
      {togri && (
        <div className="hint" style={{ marginTop: 10 }}>
          Kurs narxi: {som(kursToliq)} → <b>{som(yangiKurs)}</b>.
          {qaytadi > 0 && <> Toʻlab qoʻygan pulidan bugungi hisobda {som(qaytadi)} ortib qoladi.</>}
        </div>
      )}
      {xato && <div className="hint" style={{ color: 'var(--full)' }}>{xato}</div>}
      <div className="row" style={{ marginTop: 10 }}>
        <button className="btn sm" onClick={yop} disabled={band}>Yopish</button>
        <span className="sp" />
        {bor && <button className="btn sm" onClick={olibTashla} disabled={band}>Olib tashlash</button>}
        <button className="btn pri sm" onClick={saqla} disabled={band || !togri}>{band ? '…' : 'Saqlash'}</button>
      </div>
    </div>
  )
}
