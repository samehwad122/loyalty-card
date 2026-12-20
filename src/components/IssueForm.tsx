import { useState } from 'react';
import type { FormEvent } from 'react';
import { issueCard, TOKEN_KEY } from '../lib/loyalty';
import type { StampCard } from '../lib/loyalty';

export default function IssueForm({ onIssued }: { onIssued: (c: StampCard) => void }) {
  const [name, setName] = useState('');
  const [phone, setPhone] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setErr(''); setBusy(true);
    try {
      const r = await issueCard(name.trim(), phone.trim());
      if (r.ok) { localStorage.setItem(TOKEN_KEY, r.card.token); onIssued(r.card); }
      else setErr('تأكد من الاسم ورقم الهاتف');
    } catch { setErr('تعذّر الاتصال، حاول مرة أخرى'); }
    setBusy(false);
  };

  return (
    <form className="panel" onSubmit={submit}>
      <p className="lead">اجمع ختماً مع كل طلب، واحصل على خصم يصل إلى 50%</p>
      <label>الاسم
        <input value={name} onChange={e => setName(e.target.value)} autoComplete="name" required minLength={2} maxLength={60} />
      </label>
      <label>رقم الهاتف
        <input value={phone} onChange={e => setPhone(e.target.value)} type="tel" inputMode="tel" dir="ltr"
          autoComplete="tel" placeholder="05XXXXXXXX" required />
      </label>
      {err && <p className="err" role="alert">{err}</p>}
      <button className="primary" type="submit" disabled={busy}>{busy ? 'جاري الإنشاء…' : 'إنشاء الكارت'}</button>
    </form>
  );
}
