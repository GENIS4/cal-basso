// Cal Bassó · Desar factures i DNIs a Google Drive
// Enganxa aquest codi a script.google.com amb el compte calbasso@arbecarural.cat.
// Només accepta fitxers de persones que han entrat a la web amb un correu autoritzat.

const SUPABASE_URL = 'https://ynhuveowcqwzwylxoehp.supabase.co';
const SUPABASE_KEY = 'sb_publishable__BVv1XKB4orQQghaFZ2I-A_CYOfWVOO';
const CARPETA_ARREL = 'Factures';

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
