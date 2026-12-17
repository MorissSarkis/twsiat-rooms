import Link from 'next/link';
import TopBar from '../TopBar';
import { currentUser } from '@/lib/supabase-server';
import { fmt, symName, STATE_AR, when, px, stateLabel } from '@/lib/format';

export const dynamic = 'force-dynamic';
export const metadata = { title: 'سجل الأداء — موقع توصيات', description: 'كل توصية نشرناها ونتيجتها الحقيقية، بدون حذف ولا تعديل.' };

const R = (v) => (v == null ? '—' : `${Number(v) >= 0 ? '+' : ''}${fmt(v, 2)}R`);

const MONTHS_AR = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
const monthKey = (t) => new Date(t).toLocaleDateString('en-CA', { timeZone: 'Asia/Riyadh' }).slice(0, 7);   // 2026-12
const monthName = (k) => `${MONTHS_AR[Number(k.slice(5, 7)) - 1]} ${k.slice(0, 4)}`;

export default async function Record({ searchParams }) {
  const { sb, profile } = await currentUser();
  const { data } = await sb.rpc('track_record', { p_limit: 500 });
  const allTrades = data?.trades || [];
  // monthly view: one month at a time (by close date); every month and the full history stay one click away
  const months = [...new Set(allTrades.map((t) => monthKey(t.closed_at)))].sort().reverse();
  const thisMonth = monthKey(new Date());
  const okM = (v) => /^\d{4}-\d{2}$/.test(v || '');
  let from = null, to = null, sel;
  if (okM(searchParams?.from) && okM(searchParams?.to)) {           // a range the visitor picked, e.g. Nov → Dec
    [from, to] = [searchParams.from, searchParams.to].sort(); sel = 'range';
  } else if (searchParams?.m === 'all') sel = 'all';
  else sel = okM(searchParams?.m) ? searchParams.m : thisMonth;      // default: the current month
  const trades = sel === 'all' ? allTrades
    : sel === 'range' ? allTrades.filter((t) => { const k = monthKey(t.closed_at); return k >= from && k <= to; })
    : allTrades.filter((t) => monthKey(t.closed_at) === sel);
  const bySym = {};
  for (const t of trades) {
    const s = (bySym[t.symbol] ||= { symbol: t.symbol, trades: 0, wins: 0, total_r_partial: 0, total_r_tp1only: 0, since: t.closed_at });
    s.trades += 1; if (Number(t.result_r_partial) > 0) s.wins += 1;
    s.total_r_partial += Number(t.result_r_partial || 0); s.total_r_tp1only += Number(t.result_r_tp1only || 0);
    if (t.closed_at < s.since) s.since = t.closed_at;
  }
  const summary = Object.values(bySym).map((s) => ({ ...s, win_rate: (100 * s.wins) / s.trades })).sort((a, b) => b.trades - a.trades);
  const period = sel === 'all' ? 'كل الفترة' : sel === 'range' ? (from === to ? monthName(from) : `من ${monthName(from)} لـ ${monthName(to)}`) : monthName(sel);
  const pick = months.includes(thisMonth) ? months : [thisMonth, ...months];
  const all = summary.reduce((a, s) => ({
    trades: a.trades + s.trades, wins: a.wins + s.wins,
    p: a.p + Number(s.total_r_partial), t: a.t + Number(s.total_r_tp1only),
  }), { trades: 0, wins: 0, p: 0, t: 0 });

  return (
    <>
      <TopBar profile={profile} />
      <main className="wrap grid">
        <h1>سجل الأداء</h1>
        <div className="muted" style={{ lineHeight: 1.8 }}>
          كل توصية بننشرها بتنتابع تلقائياً على أسعار السوق الحقيقية لحد ما تسكّر، وبتنعرض هون بنتيجتها، ربح أو خسارة،
          بدون حذف ولا تعديل. الـ R يعني الربح مقارنة بالمخاطرة: +1R ربح بقد مسافة الستوب، و −1R ضرب الستوب.
        </div>

        <div className="row" style={{ gap: 8, flexWrap: 'wrap' }}>
          {pick.map((k) => (
            <Link key={k} href={`/record?m=${k}`} className={k === sel ? 'btn' : 'btn ghost'} style={{ minHeight: 34, padding: '0 12px' }}>{monthName(k)}</Link>
          ))}
          <Link href="/record?m=all" className={sel === 'all' ? 'btn' : 'btn ghost'} style={{ minHeight: 34, padding: '0 12px' }}>كل الفترة</Link>
        </div>
        {pick.length > 1 && (
          <form method="get" action="/record" className="row" style={{ gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
            <span className="muted">من</span>
            <select name="from" defaultValue={from || pick[pick.length - 1]}>{[...pick].reverse().map((k) => <option key={k} value={k}>{monthName(k)}</option>)}</select>
            <span className="muted">لـ</span>
            <select name="to" defaultValue={to || pick[0]}>{pick.map((k) => <option key={k} value={k}>{monthName(k)}</option>)}</select>
            <button className="btn ghost" style={{ minHeight: 34, padding: '0 12px' }}>اعرض</button>
          </form>
        )}

        <div className="grid g2">
          <div className="card hl grid" style={{ gap: 6 }}>
            <div className="muted">كل الأدوات · <b>{period}</b></div>
            <b style={{ fontSize: 22 }}>{all.trades} صفقة مسكّرة</b>
            <div>نسبة النجاح: <b>{all.trades ? `${fmt((100 * all.wins) / all.trades, 0)}%` : '—'}</b></div>
            <div>نص عند الهدف 1 والباقي للهدف 2: <b className={all.p >= 0 ? 'ok ltr' : 'bad ltr'}>{all.trades ? R(all.p) : '—'}</b></div>
            <div>الهدف 1 بس: <b className={all.t >= 0 ? 'ok ltr' : 'bad ltr'}>{all.trades ? R(all.t) : '—'}</b></div>
          </div>
          <div className="card grid" style={{ gap: 6 }}>
            <div>صفقات شغّالة هلق: <b>{data?.open_now ?? 0}</b></div>
            <div>أوامر معلّقة ما اتفعّلت وانلغت: <b>{data?.not_triggered ?? 0}</b></div>
            <div className="muted">تفاصيل الصفقات الشغّالة (الدخول والستوب والأهداف) داخل الغرف بس.</div>
            {!profile && <Link className="btn" href="/login">ادخل للغرف</Link>}
          </div>
        </div>

        {summary.length > 0 && (
          <div className="card">
            <table>
              <thead><tr><th>الأداة</th><th>صفقات</th><th>نجاح</th><th>نص/نص</th><th>الهدف 1 بس</th><th>أول صفقة</th></tr></thead>
              <tbody>{summary.map((s) => (
                <tr key={s.symbol}>
                  <td>{symName(s.symbol)}</td><td>{s.trades}</td><td>{fmt(s.win_rate, 0)}%</td>
                  <td className={Number(s.total_r_partial) >= 0 ? 'ok ltr' : 'bad ltr'}>{R(s.total_r_partial)}</td>
                  <td className={Number(s.total_r_tp1only) >= 0 ? 'ok ltr' : 'bad ltr'}>{R(s.total_r_tp1only)}</td>
                  <td className="ltr">{s.since ? new Date(s.since).toISOString().slice(0, 10) : '—'}</td>
                </tr>))}
              </tbody>
            </table>
          </div>
        )}

        <h2>الصفقات المسكّرة · {period}</h2>
        {trades.length === 0 ? <div className="card muted">ما في صفقات مسكّرة بهالفترة.</div> : (
          <div className="card" style={{ overflowX: 'auto' }}>
            <table>
              <thead><tr><th>تاريخ النشر</th><th>الأداة</th><th>الاتجاه</th><th>الدخول</th><th>الستوب</th><th>الهدف 1</th><th>الهدف 2 · 3</th><th>النتيجة</th><th>نص/نص</th><th>الهدف 1 بس</th></tr></thead>
              <tbody>{trades.map((t) => (
                <tr key={t.id}>
                  <td className="ltr">{when(t.published_at)}</td>
                  <td>{symName(t.symbol)}</td>
                  <td><span className={`badge ${t.side === 'BUY' ? 'buy' : 'sell'}`}>{t.side === 'BUY' ? 'شراء' : 'بيع'}</span></td>
                  <td className="ltr">{px(t.symbol, t.entry)}</td><td className="ltr">{px(t.symbol, t.stop_loss)}</td>
                  <td className="ltr">{px(t.symbol, t.tp1)}</td><td className="ltr">{px(t.symbol, t.tp2)}{t.tp3 != null && <> · {px(t.symbol, t.tp3)}</>}</td>
                  <td>{stateLabel(t)}</td>
                  <td className={Number(t.result_r_partial) >= 0 ? 'ok ltr' : 'bad ltr'}>{R(t.result_r_partial)}</td>
                  <td className={Number(t.result_r_tp1only) >= 0 ? 'ok ltr' : 'bad ltr'}>{R(t.result_r_tp1only)}</td>
                </tr>))}
              </tbody>
            </table>
          </div>
        )}
        <div className="note">الأداء السابق ما بيضمن نتائج مستقبلية. التداول فيه مخاطرة عالية بخسارة رأس المال.</div>
      </main>
    </>
  );
}
