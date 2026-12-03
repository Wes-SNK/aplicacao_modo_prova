/* Gestão por turma. Um vínculo de avaliação em uso por turma, mantido por
 * teacher_class_set_exam. Não cria nem exclui provas ou tentativas.
 */
(()=>{
 "use strict";
 if(document.body.dataset.teacherPage!=="turmas")return;
 const mp=window.ModeProva;
 const $=id=>document.getElementById(id);
 let overview={classes:[],exams:[]};
 let selectedGroup=new URLSearchParams(window.location.search).get("turma")||"";
 let saving=false;
 const status=message=>$("classManagerMessage").textContent=message;
 const examQuery=slug=>/^preset-[0-9a-f]{32}$/.test(slug)
    ? "?exame="+encodeURIComponent(slug)
    :slug==="simulado-4bim-1b-2026"?"?avaliacao=simulado"
    :slug==="prova-4bim-1b-2026"?"?avaliacao=prova":"?avaliacao=anterior";
 const scopedUrl=(page,slug,group)=>{
    const query=examQuery(slug);
    return page+query+(query?"&":"?")+"turma="+encodeURIComponent(group);
 };
 async function trpc(name,args={}){
   const s=await mp.validTeacherSession();
   if(!s?.access_token)throw Error("Sessão encerrada. Entre novamente como professor.");
   return mp.rpc(name,args,s.access_token);
 }
 function clear(el){el.textContent="";}
 function el(tag,className,textValue){
   const n=document.createElement(tag);
   if(className)n.className=className;
   if(textValue!==undefined)n.textContent=String(textValue);
   return n;
 }
 function setLinks(rec){
   const available=!!rec?.exam_slug;
   const links=[
     ["classMonitorLink","sala-espera.html"],
     ["classResultsLink","painel.html"],
     ["classQuestionsLink","questoes.html"]
   ];
   for(const [id,page] of links){
     const node=$(id);
     node.classList.toggle("hidden",!available);
     if(available)node.href=scopedUrl(page,rec.exam_slug,rec.class_group);
     else node.removeAttribute("href");
   }
   const studentUrl=new URL("turma.html?turma="+encodeURIComponent(rec.class_group),window.location.href).href;
   $("classStudentLink").href=studentUrl;
   $("classStudentLink").textContent="Abrir link da turma";
   $("classCopyLink").disabled=false;
   $("classCopyLink").dataset.url=studentUrl;
 }
 function renderSelection(){
   const rec=overview.classes.find(c=>c.class_group===selectedGroup);
   const detail=$("classDetailPanel");
   detail.classList.toggle("hidden",!rec);
   if(!rec)return;
   $("classDetailName").textContent=rec.class_group;
   $("classDetailStudents").textContent=rec.student_count+" estudantes cadastrados";
   const select=$("classExamSelect");
   clear(select);
   select.add(new Option("Selecione uma avaliação…",""));
   for(const exam of overview.exams){
     select.add(new Option(exam.title+" — "+exam.question_count+" questões"+
       (exam.is_active?" • publicada":" • fora do ar"),exam.slug));
   }
   select.value=rec.exam_slug||"";
   $("classSelectedExam").textContent=rec.exam_title||"Nenhuma avaliação em uso";
   $("classExamStatus").textContent=rec.exam_slug
     ?(rec.exam_is_active?"Avaliação publicada":"Avaliação ainda não publicada")+
       " • "+rec.question_count+" questão(ões) • "+
       rec.attempt_count+" tentativa(s) registrada(s)."+
       (rec.help_count?" "+rec.help_count+" pedido(s) de ajuda pendente(s).":"")
     :"Selecione e salve uma avaliação para habilitar a sala de espera.";
   $("classSetExam").disabled=true;
   $("classSelectionWarning").classList.add("hidden");
   setLinks(rec);
   window.ModeProvaUpdateClassNavigation?.(rec);
 }
 function renderClasses(){
   const container=$("classList");
   clear(container);
   for(const rec of overview.classes){
     const btn=el("button","class-selection-card"+(selectedGroup===rec.class_group?" selected":""));
     btn.type="button";
     btn.setAttribute("aria-pressed",String(selectedGroup===rec.class_group));
     btn.append(el("strong",null,rec.class_group),
       el("span",null,rec.student_count+" estudantes"),
       el("small",null,rec.exam_title||"Sem avaliação selecionada"));
     btn.addEventListener("click",()=>{
       selectedGroup=rec.class_group;
       const newUrl="turmas.html?turma="+encodeURIComponent(selectedGroup);
       window.history.replaceState(null,"",newUrl);
       renderClasses();renderSelection();
     });
     container.appendChild(btn);
   }
   if(!overview.classes.length)container.append(el("p","muted","Nenhuma turma cadastrada."));
 }
 async function refresh(){
   try{
     status("Consultando turmas e avaliações…");
     const data=await trpc("teacher_class_overview");
     if(!Array.isArray(data?.classes)||!Array.isArray(data?.exams))throw Error("Resposta inesperada do servidor");
     overview=data;
     if(!overview.classes.some(c=>c.class_group===selectedGroup))
       selectedGroup=overview.classes[0]?.class_group||"";
     renderClasses();renderSelection();
     status("Turmas atualizadas. Escolha a turma e configure a avaliação em uso.");
   }catch(e){
     status("Não foi possível carregar as turmas: "+(e.message||e));
   }
 }
 $("classExamSelect").addEventListener("change",()=>{
   const rec=overview.classes.find(c=>c.class_group===selectedGroup);
   const selected=$("classExamSelect").value;
   $("classSetExam").disabled=saving||!selected||selected===rec?.exam_slug;
   $("classSelectionWarning").classList.toggle("hidden",!selected||selected===rec?.exam_slug);
 });
 $("classSetExam").addEventListener("click",async()=>{
   const slug=$("classExamSelect").value;
   const rec=overview.classes.find(c=>c.class_group===selectedGroup);
   if(!rec||!slug||saving||slug===rec.exam_slug)return;
   const exam=overview.exams.find(e=>e.slug===slug);
   if(!window.confirm("Definir “"+(exam?.title||slug)+"” para a turma "+selectedGroup+
     "? A sala de espera utilizará esta avaliação. As notas de avaliações anteriores serão preservadas."))return;
   saving=true;$("classSetExam").disabled=true;
   try{
     // Exige confirmação adicional apenas se a troca afetar tentativas ou sala ocupada.
     let result;
     try{
       result=await trpc("teacher_class_set_exam",{
         p_class_group:selectedGroup,p_exam_slug:slug,p_confirm_active:false
       });
     }catch(err){
       if(!String(err.message||"").includes("CONFIRMACAO_TROCA_COM_TENTATIVAS"))throw err;
       const detail=String(err.message).split("CONFIRMACAO_TROCA_COM_TENTATIVAS:")[1]||"Há alunos ativos.";
       const confirmed=window.confirm(
         "Atenção: "+detail.trim()+"\n\n"+
         "As tentativas já iniciadas permanecerão na prova original, sem exclusão "+
         "de respostas ou notas. A turma passará a usar a nova avaliação; "+
         "estudantes na sala precisarão entrar novamente.\n\n"+
         "Confirmar a alteração mesmo assim?"
       );
       if(!confirmed){status("Troca cancelada. Avaliação anterior mantida.");return;}
       result=await trpc("teacher_class_set_exam",{
         p_class_group:selectedGroup,p_exam_slug:slug,p_confirm_active:true
       });
     }
     if(!result?.ok)throw Error("O servidor não confirmou a seleção.");
     await refresh();
     $("classSelectionWarning").classList.add("hidden");
     status("Avaliação em uso atualizada para "+selectedGroup+".");
   }catch(e){
     status("Não foi possível alterar a avaliação: "+(e.message||e));
     $("classSetExam").disabled=false;
   }finally{saving=false;const current=overview.classes.find(c=>c.class_group===selectedGroup);
     $("classSetExam").disabled=!slug||slug===current?.exam_slug;}
 });
 $("classCopyLink").addEventListener("click",async()=>{
   const url=$("classCopyLink").dataset.url;
   if(!url)return;
   try{await navigator.clipboard.writeText(url);status("Link fixo da turma copiado.");}
   catch{window.prompt("Copie o link da turma:",url);}
 });
 $("classRefresh").addEventListener("click",refresh);
 refresh();
})();
