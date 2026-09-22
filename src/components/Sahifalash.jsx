/* ============================================================
   Sahifalash — uzun roʻyxatni 50 talik boʻlaklarga boʻlish.
   sahifa: 0 dan boshlanadi. jami: umumiy yozuvlar soni.
   ============================================================ */
export const SAHIFA_HAJMI = 50

/* 1 … 4 5 [6] 7 8 … 20 — koʻrsatiladigan tugmalar */
function raqamlar(joriy, soni) {
  if (soni <= 7) return Array.from({ length: soni }, (_, i) => i)
  const s = new Set([0, soni - 1, joriy - 1, joriy, joriy + 1])
  if (joriy <= 2) [1, 2, 3].forEach((i) => s.add(i))
  if (joriy >= soni - 3) [soni - 4, soni - 3, soni - 2].forEach((i) => s.add(i))
  const r = [...s].filter((i) => i >= 0 && i < soni).sort((a, b) => a - b)
  const natija = []
  r.forEach((i, k) => {
    if (k > 0 && i - r[k - 1] > 1) natija.push('…' + i)
    natija.push(i)
  })
  return natija
}

export function Sahifalash({ sahifa, jami, hajm = SAHIFA_HAJMI, ozgar, band = false }) {
  const soni = Math.max(1, Math.ceil((jami || 0) / hajm))
  const dan = jami ? sahifa * hajm + 1 : 0
  const gacha = Math.min(jami || 0, (sahifa + 1) * hajm)

  const bor = (i) => {
    if (band || i === sahifa || i < 0 || i >= soni) return
    ozgar(i)
    try { window.scrollTo({ top: 0, behavior: 'smooth' }) } catch { /* eski brauzer */ }
  }

  return (
    <div className="sahifalash">
      <span className="muted num">
        {jami ? `${dan}–${gacha}` : 0} / {jami || 0} ta
      </span>
      {soni > 1 && (
        <div className="sahifalash-t">
          <button type="button" className="btn sm" disabled={band || sahifa === 0}
            onClick={() => bor(sahifa - 1)} aria-label="Oldingi sahifa">‹</button>
          {raqamlar(sahifa, soni).map((i) => typeof i === 'string'
            ? <span key={i} className="sahifalash-n muted">…</span>
            : (
              <button type="button" key={i} disabled={band}
                className={`btn sm num sahifalash-r${i === sahifa ? ' on' : ''}`}
                aria-current={i === sahifa ? 'page' : undefined}
                onClick={() => bor(i)}>{i + 1}</button>
            ))}
          <button type="button" className="btn sm" disabled={band || sahifa >= soni - 1}
            onClick={() => bor(sahifa + 1)} aria-label="Keyingi sahifa">›</button>
        </div>
      )}
    </div>
  )
}
