import { QRCodeSVG } from 'qrcode.react';
import type { StampCard } from '../lib/loyalty';

interface Props { card: StampCard; offline: boolean; onLogout: () => void }

const ordersLeft = (n: number) => (n === 1 ? 'طلب واحد' : n === 2 ? 'طلبين' : `${n} ${n <= 10 ? 'طلبات' : 'طلباً'}`);

export default function CardView({ card, offline, onLogout }: Props) {
  const { stamps, discount } = card;
  const target = Math.max(card.target, ...card.tiers.map(t => t.stamp_no));
  const tiers = card.tiers;
  const bySlot = new Map(tiers.map(t => [t.stamp_no, t]));
  const next = tiers.find(t => t.stamp_no > stamps);

  const status = stamps >= target
    ? `اكتملت أختامك! خصمك ${discount}% على طلبك القادم`
    : next
      ? `باقي ${ordersLeft(next.stamp_no - stamps)} ${next.gift ? `للحصول على هدية: ${next.gift}` : `للوصول لخصم ${next.discount}%`}`
      : 'استمر في جمع الأختام';

  return (
    <>
      <section className="card" aria-label="الأختام">
        <div className="card-main">
          <div className="card-top">
            <div><small>الاسم</small><strong>{card.name}</strong></div>
            <div className="badge"><b>{discount}%</b><small>خصمك الحالي</small></div>
          </div>

          <div className="stamps" role="list">
            {Array.from({ length: target }, (_, i) => i + 1).map(n => {
              const t = bySlot.get(n);
              const mark = t?.gift ? '🎁' : t && t.discount > 0 ? `${t.discount}%` : null;
              return (
                <div key={n} role="listitem" className={`stamp${n <= stamps ? ' on' : ''}`}
                  aria-label={`ختم ${n}${n <= stamps ? ' مكتمل' : ''}${t?.gift ? `، هدية ${t.gift}` : ''}`}>
                  <span>{n}</span>
                  {mark && <small>{mark}</small>}
                </div>
              );
            })}
          </div>
          <p className="status">{status}</p>
        </div>

        <div className="card-side">
          <div className="qr"><QRCodeSVG value={card.token} size={200} level="M" marginSize={0} bgColor="#ffffff" fgColor="#2E3A38" /></div>
          <p className="hint">اعرض هذا الكود للكاشير عند كل طلب</p>
        </div>
      </section>

      {offline && <p className="offline">لا يوجد اتصال، قد لا تكون الأختام محدّثة</p>}
      <button className="link" onClick={onLogout}>ليس حسابك؟ تبديل الحساب</button>
      <div className="page-space" aria-hidden="true" />
    </>
  );
}
