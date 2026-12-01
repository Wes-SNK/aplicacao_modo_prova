/* Notas exibidas em escala 0..10. Histórico bruto permanece preservado. */
(function(root){
 "use strict";
 function toTen(score,maxScore){
   if(score===null||score===undefined)return null;
   const maximum=Number(maxScore),value=Number(score);
   if(!Number.isFinite(maximum)||maximum<=0||!Number.isFinite(value))return null;
   return Math.round(Math.min(10,Math.max(0,value/maximum*10))*100)/100;
 }
 function display(score,maxScore){
   const value=toTen(score,maxScore);
   return value==null?"—":value.toLocaleString("pt-BR",{minimumFractionDigits:2,maximumFractionDigits:2})+" / 10,00";
 }
 const api=Object.freeze({toTen,display});
 root.ModoProvaGrades=api;
 if(typeof module!=="undefined"&&module.exports)module.exports=api;
})(typeof window!=="undefined"?window:globalThis);
