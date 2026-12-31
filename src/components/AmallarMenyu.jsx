import { useEffect, useRef, useState } from 'react'

/* ============================================================
   "AMALLAR" — kam ishlatiladigan amallar bitta tugma ostida.
   guruhlar: [{ nom, amallar: [{ n, izoh?, bos }] }]
   Boʻsh guruh koʻrinmaydi, birorta amal boʻlmasa tugma ham yoʻq.
   ============================================================ */
export default function AmallarMenyu({ guruhlar }) {
  const [ochiq, setOchiq] = useState(false)
  const quti = useRef(null)

  useEffect(() => {
    if (!ochiq) return
    const tashqari = (e) => { if (!quti.current?.contains(e.target)) setOchiq(false) }
    /* Esc avval menyuni yopadi, oynaning oʻzini emas */
    const esc = (e) => { if (e.key === 'Escape') { e.stopPropagation(); setOchiq(false) } }
    document.addEventListener('mousedown', tashqari)
    document.addEventListener('keydown', esc, true)
    return () => {
      document.removeEventListener('mousedown', tashqari)
      document.removeEventListener('keydown', esc, true)
    }
  }, [ochiq])

  const bor = guruhlar.filter((g) => g.amallar.length > 0)
  if (bor.length === 0) return null
  /* bitta amal uchun menyu ortiqcha — tugmaning oʻzi chiqadi */
  if (bor.length === 1 && bor[0].amallar.length === 1) {
    const a = bor[0].amallar[0]
    return <button type="button" className="btn" onClick={a.bos}>{a.n}</button>
  }

  return (
    <div className="amallar" ref={quti}>
      <button type="button" className="btn" aria-expanded={ochiq} onClick={() => setOchiq(!ochiq)}>
        Amallar <span aria-hidden="true">{ochiq ? '▾' : '▴'}</span>
      </button>
      {ochiq && (
        <div className="amallar-r">
          {bor.map((g) => (
            <div key={g.nom}>
              <div className="amallar-g">{g.nom}</div>
              {g.amallar.map((a) => (
                <button type="button" key={a.n} onClick={() => { setOchiq(false); a.bos() }}>
                  {a.n}
                  {a.izoh && <span>{a.izoh}</span>}
                </button>
              ))}
            </div>
          ))}
        </div>
      )}
    </div>
  )
}
