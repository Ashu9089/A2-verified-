const prefix = 'inlist-v2-shell-';
const cache = prefix + '110';
const shell = ['./','index.html','styles.css','app.js','navigation-history.js','app.js?v=110','api.js','config.js','ui.js','modules.js','chat-center.js','company-directory.js','developer.js','staff-trash.js','subscription-billing.js','staff-lifecycle.js','support-tickets.js','support-access.js','app-policy.html','app-policy.css','hr-extensions.js','recruitment.js','jobs/','jobs/index.html','jobs/jobs.css','jobs/jobs.js','jobs/jobs.js?v=53','branch-transfer.js','employee-feedback.js','smart-roster.js','biometric-health.js','platform.js','registration.js','regional.js','maintenance.js','photos.js','payroll-center.js','calendar.js','register-report.js','continuous-duty.js','attendance-analysis.js','dashboard.js','dashboard-history.js','duty-shortage.js','roster-import.js','roster-import-logic.js','roster-file-import.js','roster-photo-ocr.js','appointment-center.js','developer-appointments.js','developer-notifications.js','developer-backup.js','backup-parts.js','employee-import.js','employee-code-correction.js','geo-punch-policy.js','staff-home.js','mobile-profile.js','staff-qr-scanner.js','face-pilot.js','vendor/jsqr-1.4.0.js','owner-qr.js','appointment-pdf.js','appointment-terms.js','owner-access.js','leave-center.js','leave-handover.js','missed-punch.js','swap-center.js','developer-swap-approval.js','id-card.css','id-card.html','id-card-public.js','id-card-public.js?v=40','id-card-render.js','id-card-download.js','id-card-action.js','qr.js','manifest.webmanifest','icon.png','icon512.png'];
const scope = self.registration.scope;
self.addEventListener('install', e => e.waitUntil(caches.open(cache).then(c => c.addAll(shell)).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k.startsWith(prefix) && k !== cache).map(k => caches.delete(k)))).then(() => self.clients.claim())));
self.addEventListener('fetch', e => {
  if (e.request.method !== 'GET' || !e.request.url.startsWith(scope)) return;
  e.respondWith(fetch(e.request,{cache:'no-cache'}).catch(async () => {
    const c = await caches.open(cache);
    return await c.match(e.request) || new Response('Offline. Please reconnect and reopen IN-LIST.', {status:503, headers:{'Content-Type':'text/plain; charset=utf-8'}});
  }));
});
