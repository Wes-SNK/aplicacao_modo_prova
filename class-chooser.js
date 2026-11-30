/* Página pública: lista somente as turmas com avaliação preparada.
 * Não exibe alunos, gabaritos ou avaliação em aplicação.
 */
(()=>{
 "use strict";
 const list=document.getElementById("publicClassList");
 const message=document.getElementById("publicClassMessage");
 const retry=document.getElementById("publicClassRetry");
 let busy=false;
 async function load(){
  if(busy)return;
  busy=true;retry.classList.add("hidden");
  message.textContent="Consultando turmas disponíveis…";
  list.textContent="";
  try{
   const data=await window.ModeProva.rpc("student_class_directory");
   if(!Array.isArray(data?.classes))throw Error("Resposta inválida do servidor.");
   for(const item of data.classes){
    if(typeof item.class_group!=="string")continue;
    const a=document.createElement("a");
    a.className="class-selection-card";
    a.href="turma.html?turma="+encodeURIComponent(item.class_group);
    const title=document.createElement("strong");
    title.textContent=item.class_group;
    const note=document.createElement("span");
    note.textContent="Entrar na sala de espera";
    a.append(title,note);
    list.appendChild(a);
   }
   message.textContent=list.children.length
     ?"Selecione a turma para continuar."
     :"Nenhuma turma possui sala de espera preparada neste momento. Consulte o professor.";
  }catch(err){
   message.textContent="Não foi possível consultar as turmas: "+
     (err.message||"Tente novamente.");
   retry.classList.remove("hidden");
  }finally{busy=false;}
 }
 retry.addEventListener("click",load);
 load();
})();
