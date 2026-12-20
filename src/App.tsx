import { useCallback, useEffect, useState } from 'react';
import logo from './assets/logo.png';
import IssueForm from './components/IssueForm';
import CardView from './components/CardView';
import { getCard, TOKEN_KEY } from './lib/loyalty';
import type { StampCard } from './lib/loyalty';

const POLL_MS = 10_000;

function initialToken(): string | null {
  const fromUrl = new URLSearchParams(window.location.search).get('c');
  if (fromUrl) {
    localStorage.setItem(TOKEN_KEY, fromUrl);
    window.history.replaceState(null, '', window.location.pathname); // يشيل الكود من الرابط
    return fromUrl;
  }
  return localStorage.getItem(TOKEN_KEY);
}

export default function App() {
  const [card, setCard] = useState<StampCard | null>(null);
  const [loading, setLoading] = useState(true);
  const [offline, setOffline] = useState(false);

  const load = useCallback(async (token: string) => {
    try {
      const r = await getCard(token);
      if (r.ok) { setCard(r.card); setOffline(false); }
      else { localStorage.removeItem(TOKEN_KEY); setCard(null); }
    } catch { setOffline(true); }
  }, []);

  useEffect(() => {
    const t = initialToken();
    (t ? load(t) : Promise.resolve()).finally(() => setLoading(false));
  }, [load]);

  // تحديث تلقائي عشان الختم يظهر بعد ما الكاشير يمسح
  useEffect(() => {
    if (!card) return;
    const tick = () => { if (document.visibilityState === 'visible') void load(card.token); };
    const id = setInterval(tick, POLL_MS);
    document.addEventListener('visibilitychange', tick);
    return () => { clearInterval(id); document.removeEventListener('visibilitychange', tick); };
  }, [card, load]);

  const logout = () => { localStorage.removeItem(TOKEN_KEY); setCard(null); };

  return (
    <main className="page">
      <header className="brand">
        <img src={logo} alt="Petals & Pots" />
        <span>Petals &amp; Pots</span>
      </header>
      {loading ? <div className="spinner" aria-label="جاري التحميل" />
        : card ? <CardView card={card} offline={offline} onLogout={logout} />
        : <IssueForm onIssued={setCard} />}
    </main>
  );
}
