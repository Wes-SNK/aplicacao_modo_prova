/* Painel do professor: três visualizações e histórico geral paginado.
 * O histórico é lido somente via RPC autenticada; nenhuma linha de nota é alterada.
 * Evita carregar todas as provas em cada atualização do monitoramento.
 */
(()=>{
 "use strict";
 if(document.body.dataset.teacherPage!=="painel")return;
 const mp=window.ModeProva;
 const $=id=>document.getElementById(id);
 const tabs=[...document.querySelectorAll("[data-view-target]")];
 const panes=[...document.querySelectorAll("[data-control-view]")];
 const descriptions={
   live:"Presença, liberação das provas e progresso dos alunos nesta turma.",
   results:"Tentativas, ocorrências e resultados da avaliação em uso nesta turma.",
   history:"Notas preservadas de todas as avaliações e turmas, inclusive novas tentativas."
 };
 const state={view:"live",page:1,rows:[],total:0,totalPages:1,loading:false,
   requestId:0,loaded:false,exporting:false,searchTimer:null};

 const csvCell=value=>{
   let s=String(value??"");
   // Impede interpretação de conteúdo de cadastro como fórmula em planilhas.
   if(/^[\s]*[=+\-@]/.test(s))s="'"+s;
   return '"'+s.replaceAll('"','""')+'"';
 };
 const status=text=>{$("generalHistoryStatus").textContent=text;};
 const filters=()=>({
   p_search:$("generalHistorySearch").value.trim()||null,
   p_class_group:$("generalHistoryClass").value||null,
   p_exam_slug:$("generalHistoryExam").value||null
 });
 async function trpc(args){
   const session=await mp.validTeacherSession();
   if(!session?.access_token)throw new Error("Sessão do professor encerrada.");
   return mp.rpc("teacher_grade_history_overview",args,session.access_token);
 }
 function fillSelect(id,items,placeholder){
   const select=$(id),current=select.value;
   select.textContent="";
   select.add(new Option(placeholder,""));
   for(const item of items){
     if(typeof item==="string")select.add(new Option(item,item));
     else if(item?.slug)select.add(new Option(item.title||item.slug,item.slug));
   }
   if([...select.options].some(o=>o.value===current))select.value=current;
 }
 function render(data){
   const body=$("generalHistoryTable").querySelector("tbody");
   body.textContent="";
   const records=Array.isArray(data.rows)?data.rows:[];
   state.rows=records;state.total=data.total||0;
   state.totalPages=Math.max(1,data.total_pages||1);
   state.page=Math.max(1,Math.min(data.page||1,state.totalPages));
   for(const row of records){
     const tr=document.createElement("tr");
     const grade=window.ModoProvaGrades.display(row.score,row.max_score);
     const fields=[
       row.student_name,
       row.class_group||"—",
       row.exam_title||row.exam_slug||"Avaliação",
       mp.formatDateTime(row.submitted_at),
       grade,
       row.submission_reason==="time_expired"?"Tempo encerrado":
       row.submission_reason==="occurrence_limit"?"Limite de ocorrências":
       row.submission_reason||"Finalização"
     ];
     fields.forEach(value=>{
       const td=document.createElement("td");td.textContent=value;tr.appendChild(td);
     });
     body.appendChild(tr);
   }
   if(!records.length){
     const tr=document.createElement("tr"),td=document.createElement("td");
     td.colSpan=6;td.textContent="Nenhuma nota corresponde aos filtros selecionados.";
     tr.appendChild(td);body.appendChild(tr);
   }
   $("generalHistoryPrev").disabled=state.page<=1;
   $("generalHistoryNext").disabled=state.page>=state.totalPages;
   $("generalHistoryPageLabel").textContent="Página "+state.page+" de "+state.totalPages;
   status(state.total+" registro(s) no filtro — "+records.length+" nesta página. Atualizado em "+
     new Date().toLocaleTimeString("pt-BR")+".");
   fillSelect("generalHistoryClass",data.classes||[],"Todas as turmas");
   fillSelect("generalHistoryExam",data.exams||[],"Todas as avaliações");
 }
 async function load(page=state.page){
   if(state.exporting)return;
   const req=++state.requestId;
   state.loading=true;
   status("Consultando histórico geral…");
   try{
     const data=await trpc({...filters(),p_page:page,
       p_page_size:Number($("generalHistoryPageSize").value)||20});
     if(req!==state.requestId)return;
     if(!data||!Array.isArray(data.rows))throw new Error("Resposta inesperada do histórico.");
     state.loaded=true;
     render(data);
   }catch(err){
     if(req===state.requestId)status("Não foi possível carregar o histórico: "+(err.message||err));
   }finally{
     if(req===state.requestId)state.loading=false;
   }
 }
 function setView(view){
   if(!descriptions[view])return;
   state.view=view;
   window.ModoProvaCurrentControlView=view;
   for(const tab of tabs){
     const selected=tab.dataset.viewTarget===view;
     tab.classList.toggle("active",selected);
     tab.setAttribute("aria-selected",String(selected));
     tab.tabIndex=selected?0:-1;
   }
   for(const pane of panes){
     const hidden=pane.dataset.controlView!==view;
     pane.classList.toggle("teacher-control-view-hidden",hidden);
     pane.setAttribute("aria-hidden",String(hidden));
   }
   $("controlViewDescription").textContent=descriptions[view];
   window.dispatchEvent(new Event("modo-prova:control-view-changed"));
   if(view==="history"&&!state.loaded&&!state.loading)load(1);
 }
 function scheduleSearch(){
   clearTimeout(state.searchTimer);
   state.searchTimer=setTimeout(()=>load(1),250);
 }
 async function exportHistory(){
   if(state.exporting)return;
   state.exporting=true;
   $("generalHistoryExport").disabled=true;
   const request=filters(),rows=[];
   let page=1,totalPages=1;
   status("Preparando exportação do histórico filtrado…");
   try{
     do{
       const data=await trpc({...request,p_page:page,p_page_size:100});
       if(!Array.isArray(data?.rows))throw new Error("Não foi possível consultar os registros.");
       rows.push(...data.rows);
       totalPages=data.total_pages||1;
       status("Exportando "+rows.length+" de "+(data.total||0)+" registros…");
       page++;
     }while(page<=totalPages);
     const header=["Estudante","Turma","Avaliação","Identificador da avaliação",
       "Tentativa","Situação","Finalização","Nota (0 a 10)","Motivo"];
     const content=[header.map(csvCell).join(",")];
     for(const row of rows){
       content.push([
         row.student_name,row.class_group,row.exam_title,row.exam_slug,row.attempt_id,
         row.status,row.submitted_at,
         window.ModoProvaGrades.toTen(row.score,row.max_score)??"",
         row.submission_reason||""
       ].map(csvCell).join(","));
     }
     mp.downloadText("historico-geral-avaliacoes.csv",
       "\uFEFF"+content.join("\r\n"),"text/csv;charset=utf-8");
     status("Exportação preparada: "+rows.length+" registros do filtro selecionado.");
   }catch(err){
     status("Falha na exportação: "+(err.message||err));
   }finally{
     state.exporting=false;
     $("generalHistoryExport").disabled=false;
   }
 }
 tabs.forEach((tab,index)=>{
   tab.addEventListener("click",()=>setView(tab.dataset.viewTarget));
   tab.addEventListener("keydown",event=>{
     const delta=event.key==="ArrowRight"?1:event.key==="ArrowLeft"?-1:0;
     if(!delta)return;
     event.preventDefault();
     const next=tabs[(index+delta+tabs.length)%tabs.length];
     setView(next.dataset.viewTarget);
     next.focus();
   });
 });
 $("generalHistorySearch").addEventListener("input",scheduleSearch);
 for(const id of ["generalHistoryClass","generalHistoryExam","generalHistoryPageSize"])
   $(id).addEventListener("change",()=>load(1));
 $("generalHistoryPrev").addEventListener("click",()=>{if(state.page>1)load(state.page-1);});
 $("generalHistoryNext").addEventListener("click",()=>{if(state.page<state.totalPages)load(state.page+1);});
 $("generalHistoryRefresh").addEventListener("click",()=>load());
 $("generalHistoryExport").addEventListener("click",exportHistory);
 window.addEventListener("modo-prova:teacher-logout",()=>{
   state.rows=[];state.loaded=false;state.requestId++;
   $("generalHistoryTable").querySelector("tbody").textContent="";
 });
 // Ao iniciar, nunca invocar RPC de histórico: a consulta fica sob demanda.
 setView("live");
})();
