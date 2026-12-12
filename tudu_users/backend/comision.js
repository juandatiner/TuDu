// Comisión de tudu. El cliente siempre ve lo que paga (bruto) y el aliado lo
// que recibe (neto); la comisión no la ve ninguno. Se calcula solo aquí, en el
// servidor. Copia idéntica en tudu_allies/backend/comision.js.

// Tramos por lo que recibe el aliado (18-20%): los trabajos pequeños pagan
// más porcentaje. El IVA de la comisión va incluido aquí, no se suma aparte.
const TRAMOS = [
  { hasta: 300000, pct: 0.20 },
  { hasta: 2000000, pct: 0.19 },
  { hasta: Infinity, pct: 0.18 },
];

// Tarifa de servicio visible al cliente: recupera lo que cobra MercadoPago
// (aprox. 3,29% + $952, más IVA sobre esa tarifa). Ajustar si cambian.
const MP_PCT = 0.0329, MP_FIJO = 952, IVA = 0.19;
const TARIFA_MIN = 2000, TARIFA_MAX = 9900;

const pctPara = (neto) => TRAMOS.find(t => neto <= t.hasta).pct;

// Paso de redondeo según el tamaño: nada de "41.700", que se ve sospechoso.
const paso = (v) => (v <= 100000 ? 1000 : v <= 1000000 ? 5000 : 10000);
const arriba = (v) => Math.ceil(v / paso(v)) * paso(v);
const abajo = (v) => Math.max(paso(v), Math.floor(v / paso(v)) * paso(v));

// El aliado cotiza `neto`: ¿cuánto ve el cliente?
function brutoDesdeNeto(neto) {
  const n = abajo(Number(neto));
  const pct = pctPara(n);
  const bruto = arriba(n * (1 + pct));
  return { bruto, neto: n, comision: bruto - n, pct };
}

// El cliente ofrece o publica `bruto`: ¿cuánto ve el aliado?
function netoDesdeBruto(bruto) {
  const b = arriba(Number(bruto));
  // El tramo depende del neto, que aún no se sabe: se prueba de mayor a
  // menor porcentaje y se queda el primero cuyo neto cae en su tramo.
  for (const t of TRAMOS) {
    const neto = abajo(b / (1 + t.pct));
    if (pctPara(neto) === t.pct) return { bruto: b, neto, comision: b - neto, pct: t.pct };
  }
  const neto = abajo(b / 1.18);
  return { bruto: b, neto, comision: b - neto, pct: 0.18 };
}

// Lo que paga el cliente en el checkout: precio (ya con comisión) + tarifa.
// La tarifa se calcula sobre el total para cubrir la pasarela, redondeada a
// 500 y con tope: en trabajos grandes el resto lo absorbe la comisión, para
// que no aparezca una "tarifa" de cien mil pesos.
function totalConTarifa(bruto) {
  const costoPasarela = ((bruto * MP_PCT) + MP_FIJO) * (1 + IVA);
  const tarifa = Math.min(TARIFA_MAX, Math.max(TARIFA_MIN, Math.ceil(costoPasarela / 500) * 500));
  return { bruto, tarifa, total: bruto + tarifa };
}

module.exports = { brutoDesdeNeto, netoDesdeBruto, totalConTarifa, TRAMOS };
