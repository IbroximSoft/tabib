import { BrowserRouter, Routes, Route, Navigate } from 'react-router-dom'
import { AuthProvider, useAuth, sahifaOchiq } from './lib/auth'
import Layout from './components/Layout'
import { Kutish } from './components/Kutish'
import { lazy, Suspense, useEffect } from 'react'
import Login from './pages/Login'

/* Sahifalar kerak boʻlganda yuklanadi — dastur birinchi ochilishda
   yengilroq boʻladi. Yangi versiya chiqqanda eski oynada sahifa
   fayli topilmasa, oyna bir marta oʻzi yangilanadi. */
const SAHIFA_FAYL = []
function kechYukla(f) {
  SAHIFA_FAYL.push(f)
  return lazy(() => f().then((m) => {
    try { sessionStorage.removeItem('tabib_qayta') } catch { /* yoʻq */ }
    return m
  }).catch((e) => {
    let edi = false
    try { edi = sessionStorage.getItem('tabib_qayta') === '1' } catch { /* yoʻq */ }
    if (!edi) {
      try { sessionStorage.setItem('tabib_qayta', '1') } catch { /* yoʻq */ }
      window.location.reload()
      return new Promise(() => {})
    }
    throw e
  }))
}
const Dashboard = kechYukla(() => import('./pages/Dashboard'))
const Bemorlar = kechYukla(() => import('./pages/Bemorlar'))
const Sozlamalar = kechYukla(() => import('./pages/Sozlamalar'))
const Xonalar = kechYukla(() => import('./pages/Xonalar'))
const Bronlar = kechYukla(() => import('./pages/Bronlar'))
const Tolovlar = kechYukla(() => import('./pages/Tolovlar'))
const Hisobotlar = kechYukla(() => import('./pages/Hisobotlar'))

/* Birinchi sahifa ochilib boʻlgach qolganlari fonda yuklab qoʻyiladi —
   boʻlimga oʻtganda kutilmaydi */
function OldindanYukla() {
  useEffect(() => {
    const t = setTimeout(() => SAHIFA_FAYL.forEach((f) => f().catch(() => {})), 2500)
    return () => clearTimeout(t)
  }, [])
  return null
}

/* Rol berilmagan xodim uchun */
function HuquqYoq() {
  const { xodim, chiqish } = useAuth()
  return (
    <div className="center-note">
      <div style={{ maxWidth: 380 }}>
        <h2 style={{ fontSize: 19, marginBottom: 8 }}>Hisobingizga rol berilmagan</h2>
        <p className="muted" style={{ marginBottom: 18 }}>
          {xodim?.fish} hisobi tizimda bor, lekin unga hali rol biriktirilmagan
          yoki hisob faol emas. Adminga murojaat qiling.
        </p>
        <button className="btn" onClick={chiqish}>Chiqish</button>
      </div>
    </div>
  )
}

function Himoyalangan() {
  const { session, rol, yuklanmoqda } = useAuth()
  if (yuklanmoqda) return <Kutish />
  if (!session) return <Navigate to="/login" replace />
  if (!rol) return <HuquqYoq />
  return <><OldindanYukla /><Layout /></>
}

/* Sahifa roliga ochiqmi. Manzilni qo'lda yozib kirishning oldini
   oladi — menyuda ko'rinmagan sahifa ochilmaydi ham. */
function Sahifa({ yol, children }) {
  const { rol, can } = useAuth()
  return sahifaOchiq(rol, yol, can)
    ? <Suspense fallback={<Kutish />}>{children}</Suspense>
    : <Navigate to="/" replace />
}

function Kirilgan({ children }) {
  const { session, yuklanmoqda } = useAuth()
  if (yuklanmoqda) return <Kutish />
  if (session) return <Navigate to="/" replace />
  return children
}

export default function App() {
  return (
    <AuthProvider>
      <BrowserRouter>
        <Routes>
          <Route path="/login" element={<Kirilgan><Login /></Kirilgan>} />
          <Route element={<Himoyalangan />}>
            <Route index element={<Sahifa yol="/"><Dashboard /></Sahifa>} />
            <Route path="bemorlar"
              element={<Sahifa yol="/bemorlar"><Bemorlar /></Sahifa>} />
            <Route path="xonalar"
              element={<Sahifa yol="/xonalar"><Xonalar /></Sahifa>} />
            <Route path="bronlar"
              element={<Sahifa yol="/bronlar"><Bronlar /></Sahifa>} />
            <Route path="tolovlar"
              element={<Sahifa yol="/tolovlar"><Tolovlar /></Sahifa>} />
            <Route path="hisobot"
              element={<Sahifa yol="/hisobot"><Hisobotlar /></Sahifa>} />
            <Route path="sozlama"
              element={<Sahifa yol="/sozlama"><Sozlamalar /></Sahifa>} />
          </Route>
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
      </BrowserRouter>
    </AuthProvider>
  )
}
