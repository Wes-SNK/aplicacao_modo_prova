/* Nota na escala pedagógica de 0 a 10. Preserva os valores originais no banco
 * de dados, inclusive avaliações anteriores com máximos de 20 ou 40 pontos.
 * A prova bimestral de 03/12 possui 40 itens de 0,25 ponto (máximo 10).
 */
(function(root){
  "use strict";
  function normalize(score,maxScore){
    if(score===null||score===undefined||maxScore===null||maxScore===undefined)return null;
    const s=Number(score),m=Number(maxScore);
    if(!Number.isFinite(s)||!Number.isFinite(m)||m<=0)return null;
    return Math.round(Math.max(0,Math.min(10,s/m*10))*100)/100;
  }
  function format(score,maxScore){
    const value=normalize(score,maxScore);
    if(value===null)return "—";
    return value.toLocaleString("pt-BR",{minimumFractionDigits:2,maximumFractionDigits:2})+" / 10,00";
  }
  const api=Object.freeze({normalize,format});
  root.ModeProvaScore=api;
  if(typeof module!=="undefined"&&module.exports)module.exports=api;
})(typeof window!=="undefined"?window:globalThis);
