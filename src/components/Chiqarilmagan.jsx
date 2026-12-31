import { useCallback, useEffect, useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { db } from '../lib/supabase'
import { useAuth } from '../lib/auth'

/* ============================================================
   "TIZIMDAN CHIQARILMAGAN" OGOHLANTIRISHI

   Qachon: rejadagi chiqish sanasi oʻtgan (ertasi kundan), lekin
   bemor tizimda hali yotgan deb turibdi — koyka band, hisob ochiq.
   Kimga:  admin va buxgalter — chiqaradi; registrator — muddatini
   uzaytiradi yoki kassaga aytadi (unga pul koʻrsatilmaydi).
   Bosh sahifada admin va buxgalterda shu roʻyxat "Ketadigan
   bemorlar" ichida bor — ikki marta chiqmasin.
   ============================================================ */
const ROLLAR = ['super_admin', 'buxgalter', 'administrator']
const DAQIQA = 60000

const bugunSana = () => {
  const d = new Date()
  return new Date(d.getTime() - d.getTimezoneOffset() * DAQIQA).toISOString().slice(0, 10)
}
const kechikdi = (reja) => Math.round((new Date(bugunSana()) - new Date(reja)) / (24 * 60 * DAQIQA))

export default function Chiqarilmagan() {
  const { rol, can } = useAuth()
  const { pathname } = useLocation()
  const nav = useNavigate()
  const [royxat, setRoyxat] = useState([])
  const [ochiq, setOchiq] = useState(false)
  const kerak = ROLLAR.includes(rol) && !(pathname === '/' && (can('chiqar') || can('pul')))

  const yukla = useCallback(async () => {
    const { data, error } = await db.chiqarilmaganlar(bugunSana())
    if (!error) setRoyxat(data || [])      // aloqa uzilsa eski roʻyxat turaveradi
  }, [])

  /* sahifa almashganda, bemorlarda biror amaldan keyin va har 5 daqiqada */
  useEffect(() => {
    if (!kerak) return
    yukla()
    const t = setInterval(yukla, 5 * DAQIQA)
    window.addEventListener('tabib:yangilandi', yukla)
    return () => { clearInterval(t); window.removeEventListener('tabib:yangilandi', yukla) }
  }, [kerak, pathname, yukla])

  if (!kerak || royxat.length === 0) return null

  return (
    <div className="alert err" role="status" style={{ display: 'block', marginBottom: 14 }}>
      <div className="row" style={{ gap: 8 }}>
        <span style={{ flex: 1, minWidth: 200 }}>
          <b>{royxat.length} ta bemor tizimdan chiqarilmagan.</b>{' '}
          Muddati tugagan, lekin hali yotgan deb turibdi.
        </span>
        <button type="button" className="btn sm" aria-expanded={ochiq} onClick={() => setOchiq(!ochiq)}>
          {ochiq ? 'Yopish' : 'Koʻrish'}
        </button>
      </div>
      {ochiq && (
        <>
          <p className="muted" style={{ margin: '6px 0 0' }}>
            {can('chiqar')
              ? 'Ketgan boʻlsa — chiqaring, hali yotgan boʻlsa — muddatini uzaytiring.'
              : 'Hali yotgan boʻlsa — muddatini uzaytiring, ketgan boʻlsa — buxgalterga ayting, u chiqaradi.'}
          </p>
          <div style={{ maxHeight: 280, overflowY: 'auto' }}>
            {royxat.map((r) => (
              <div className="row" key={r.yotqizish_id} style={{ marginTop: 8, flexWrap: 'nowrap' }}>
                <span style={{ flex: 1, minWidth: 0 }}>
                  <b>{r.fish}</b>
                  <span className="muted" style={{ display: 'block' }}>
                    {[r.roli === 'qarovchi' ? 'Qarovchi' : r.roli === 'farzand' ? 'Farzand' : '',
                      r.xonada ? `${r.xona}-xona · ${r.koyka}-koyka` : 'xonasiz',
                      `muddati ${new Date(r.reja_chiqish).toLocaleDateString('ru-RU')} da tugagan`,
                      `${kechikdi(r.reja_chiqish)} kun oʻtdi`].filter(Boolean).join(' · ')}
                  </span>
                </span>
                <button type="button" className="btn sm"
                  onClick={() => { setOchiq(false); nav('/bemorlar', { state: { och: r.yotqizish_id } }) }}>
                  Ochish
                </button>
              </div>
            ))}
          </div>
        </>
      )}
    </div>
  )
}
