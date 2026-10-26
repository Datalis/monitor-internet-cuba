import cron from 'node-cron';
import { getDb } from './db.js';
import { collectRipeStat } from './collectors/ripe-stat.js';
import { collectIoda } from './collectors/ioda.js';
import { collectOoni } from './collectors/ooni.js';
import { collectCloudflare } from './collectors/cloudflare.js';
import { collectMlab } from './collectors/mlab.js';
import { collectEtecsaNodes } from './collectors/etecsa-nodes.js';
import { collectOpenCellid } from './collectors/opencellid.js';
// Nodos de ETECSA en pausa: desde el 22-10-2026 bloquean la IP del VPS.
// Se reactiva con ETECSA_NODES_ENABLED=true en .env
const ETECSA_NODES_ENABLED = process.env.ETECSA_NODES_ENABLED === 'true';
import { generateWeeklyNote, checkAndReportOutage } from './collectors/ai-notes.js';

async function main() {
  console.log('Cuba Internet Monitor ETL starting...');
  await getDb();

  // Initial collection on startup
  console.log('Running initial collection...');
  await runSafe('RIPE Stat', collectRipeStat);
  await runSafe('IODA', collectIoda);
  await runSafe('OONI', collectOoni);
  await runSafe('Cloudflare', collectCloudflare);
  await runSafe('M-Lab', collectMlab);
  if (ETECSA_NODES_ENABLED) await runSafe('ETECSA Nodes', () => collectEtecsaNodes({ throughput: true }));
  await runSafe('OpenCelliD', collectOpenCellid);

  // RIPE Stat: every 5 minutes (most critical for outage detection)
  cron.schedule('*/5 * * * *', () => runSafe('RIPE Stat', collectRipeStat));

  // IODA: every 15 minutes
  cron.schedule('*/15 * * * *', () => runSafe('IODA', collectIoda));

  // OONI: every 30 minutes
  cron.schedule('*/30 * * * *', () => runSafe('OONI', collectOoni));

  // Cloudflare: every 15 minutes
  cron.schedule('7,22,37,52 * * * *', () => runSafe('Cloudflare', collectCloudflare));

  // Nodos speedtest de ETECSA: ping cada 10 min, descarga solo en la pasada de :00
  if (ETECSA_NODES_ENABLED) {
    cron.schedule('*/10 * * * *', () => runSafe('ETECSA Nodes', () =>
      collectEtecsaNodes({ throughput: new Date().getMinutes() < 10 })));
  } else {
    console.log('[ETECSA] Nodes collector disabled (ETECSA_NODES_ENABLED != true)');
  }

  // Celdas de ETECSA (OpenCelliD): una vez al dia, el dump se regenera de madrugada
  cron.schedule('15 4 * * *', () => runSafe('OpenCelliD', collectOpenCellid));

  // Speed/Latency (Cloudflare Radar): every 6 hours
  cron.schedule('0 */6 * * *', () => runSafe('Speed', collectMlab));

  // AI Notes: weekly summary every Monday at 9am Cuba time (13:00 UTC = 9am UTC-4 summer)
  cron.schedule('0 13 * * 1', () => runSafe('AI Weekly Note', generateWeeklyNote));

  // AI Notes: check for outages every 15 minutes and report if new
  cron.schedule('3,18,33,48 * * * *', () => runSafe('AI Outage Check', checkAndReportOutage));

  console.log('ETL scheduler running. Cron jobs registered.');
}

async function runSafe(name, fn) {
  try {
    await fn();
  } catch (err) {
    console.error(`[${name}] Collection failed:`, err.message);
  }
}

main().catch(err => {
  console.error('ETL fatal error:', err);
  process.exit(1);
});
