// Cal Bassó · Desar factures i justificants de despeses a Google Drive (les fotos dels DNI no es guarden mai)
// Enganxa aquest codi a script.google.com amb el compte calbasso@arbecarural.cat.
// Només accepta fitxers de persones que han entrat a la web amb un correu autoritzat.
// També fa una còpia de seguretat de totes les dades cada nit a la carpeta «Còpies de seguretat».

const SUPABASE_URL = 'https://ynhuveowcqwzwylxoehp.supabase.co';
const SUPABASE_KEY = 'sb_publishable__BVv1XKB4orQQghaFZ2I-A_CYOfWVOO';
const CARPETA_ARREL = 'Factures';
const CARPETA_COPIES = 'Còpies de seguretat';
const DIES_A_GUARDAR = 90; // les còpies més velles van a la paperera

function doPost(e) {
  try {
    const d = JSON.parse(e.postData.contents);
    if (!autoritzat(d.token)) return resposta({ ok: false, error: 'sense permís' });
    let carpeta = obtenirCarpeta(DriveApp.getRootFolder(), CARPETA_ARREL);
    (d.carpetes || []).forEach(function (nom) { carpeta = obtenirCarpeta(carpeta, String(nom)); });
    const vells = carpeta.getFilesByName(d.nom);
    while (vells.hasNext()) vells.next().setTrashed(true);
    const fitxer = carpeta.createFile(Utilities.newBlob(Utilities.base64Decode(d.dades), d.tipus, d.nom));
    return resposta({ ok: true, url: fitxer.getUrl() });
  } catch (err) {
    return resposta({ ok: false, error: String(err) });
  }
}

function doGet() { return resposta({ ok: true, app: 'Cal Bassó Drive' }); }

// Pregunta a Supabase si qui envia el fitxer és un usuari autoritzat
function autoritzat(token) {
  if (!token) return false;
  const r = UrlFetchApp.fetch(SUPABASE_URL + '/rest/v1/rpc/es_autoritzat', {
    method: 'post', contentType: 'application/json', payload: '{}', muteHttpExceptions: true,
    headers: { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + token }
  });
  return r.getResponseCode() === 200 && r.getContentText().trim() === 'true';
}

function obtenirCarpeta(pare, nom) {
  const it = pare.getFoldersByName(nom);
  return it.hasNext() ? it.next() : pare.createFolder(nom);
}

function resposta(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}

// Executa aquesta funció una vegada per donar permisos (botó "Executa")
function autoritzar() {
  DriveApp.getRootFolder();
  UrlFetchApp.fetch(SUPABASE_URL + '/auth/v1/health', { muteHttpExceptions: true, headers: { apikey: SUPABASE_KEY } });
}

// ====== Còpia de seguretat cada nit ======
// 1) Posa la clau de Supabase a: Configuració del projecte > Propietats de l'script > CLAU_COPIA
// 2) Executa una vegada «instalarCopiaNocturna» (botó Executa). A partir d'aquí es fa sola cada nit.
function copiaNocturna() {
  const clau = PropertiesService.getScriptProperties().getProperty('CLAU_COPIA');
  if (!clau) throw new Error("Falta la propietat CLAU_COPIA a la configuració del projecte");
  const r = UrlFetchApp.fetch(SUPABASE_URL + '/rest/v1/rpc/copia_seguretat', {
    method: 'post', contentType: 'application/json', muteHttpExceptions: true,
    payload: JSON.stringify({ p_clau: clau.trim() }),
    headers: { apikey: SUPABASE_KEY }
  });
  if (r.getResponseCode() !== 200) throw new Error('Supabase ha respost ' + r.getResponseCode() + ': ' + r.getContentText().slice(0, 300));
  const dades = JSON.parse(r.getContentText());
  const carpeta = obtenirCarpeta(DriveApp.getRootFolder(), CARPETA_COPIES);
  const avui = Utilities.formatDate(new Date(), 'Europe/Madrid', 'yyyy-MM-dd');
  const nom = 'Cal Bassó ' + avui + '.json';
  const vells = carpeta.getFilesByName(nom);
  while (vells.hasNext()) vells.next().setTrashed(true);
  carpeta.createFile(nom, JSON.stringify(dades, null, 1), 'application/json');
  // Esborra (a la paperera) les còpies de fa més de DIES_A_GUARDAR dies
  const limit = Date.now() - DIES_A_GUARDAR * 864e5, tots = carpeta.getFiles();
  while (tots.hasNext()) { const f = tots.next(); if (/^Cal Bassó \d{4}-\d{2}-\d{2}\.json$/.test(f.getName()) && f.getDateCreated().getTime() < limit) f.setTrashed(true); }
  Logger.log('Còpia feta: ' + nom + ' · ' + (dades.reserves || []).length + ' reserves, ' + (dades.despeses || []).length + ' despeses');
  return nom;
}

// Executa-la UNA vegada: fa la primera còpia ara i programa la còpia de cada nit (entre les 3 i les 4)
function instalarCopiaNocturna() {
  ScriptApp.getProjectTriggers().forEach(function (t) { if (t.getHandlerFunction() === 'copiaNocturna') ScriptApp.deleteTrigger(t); });
  ScriptApp.newTrigger('copiaNocturna').timeBased().everyDays(1).atHour(3).inTimezone('Europe/Madrid').create();
  const nom = copiaNocturna();
  Logger.log('Fet! Primera còpia: ' + nom + '. A partir d\'ara es farà sola cada nit.');
}
