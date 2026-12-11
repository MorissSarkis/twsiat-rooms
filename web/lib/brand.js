// Logo hosted on the main site (WordPress site icon, square).
export const LOGO_URL = 'https://www.twsiat.com/wp-content/uploads/2025/02/cropped-%D9%85%D9%88%D9%82%D8%B9-%D8%AA%D9%88%D8%B5%D9%8A%D8%A7%D8%AA-2.jpg';
export const WHATSAPP_URL = 'https://wa.me/97145616847';
export const wa = (text) => `${WHATSAPP_URL}?text=${encodeURIComponent(text)}`;
// Partner brokers (IB), in priority order — shown in the activation form.
export const BROKERS = ['Exness', 'AvaTrade', 'XTB', 'ATFX', 'Windsor Brokers', 'Equiti', 'Taurex', 'Ingot'];
// The pivot alerts app (separate server, login handed over with a one-time code).
export const ALERTS_URL = process.env.NEXT_PUBLIC_ALERTS_URL || 'https://alerts.twsiat.com';
