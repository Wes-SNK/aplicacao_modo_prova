/* Porta de entrada fixa da turma. Resolve o preset no servidor, sem expor
 * notas, gabaritos ou a lista de estudantes. Não cria tentativas.
 * O aluno informa seu nome apenas na página de avaliação já selecionada.
 */
(()=>{
  "use strict";
  const group=new URLSearchParams(window.location.search).get("turma");
  const message=document.getElementById("classEntryMessage");
  const retry=document.getElementById("classEntryRetry");
  document.getElementById("classEntryName").textContent=group?"Turma: "+group:"";
  function queryForExam(slug){
    if(/^preset-[0-9a-f]{32}$/.test(slug))return "?exame="+encodeURIComponent(slug);
    if(slug==="simulado-4bim-1b-2026")return "?avaliacao=simulado";
    if(slug==="prova-4bim-1b-2026")return "?avaliacao=prova";
    if(slug==="4bim-1b-2026")return "?avaliacao=anterior";
    throw new Error("A avaliação configurada não possui um endereço válido.");
  }
  let busy=false;
  async function resolve(){
    if(busy)return;
    if(!group||group.length>80){message.textContent="Link da turma inválido. Solicite ao professor um novo link.";return;}
    busy=true;retry.classList.add("hidden");
    message.textContent="Localizando a avaliação da sua turma…";
    try{
      const info=await window.ModeProva.rpc("student_class_entry",{p_class_group:group});
      if(!info?.ready)throw new Error(info?.message||"Esta turma ainda não possui uma avaliação preparada.");
      const destination="index.html"+queryForExam(info.exam_slug);
      message.textContent="Sala encontrada. Abrindo identificação do estudante…";
      window.location.replace(destination);
    }catch(err){
      message.textContent=(err.message||"Não foi possível localizar a turma.")+
        " Confirme o endereço ou solicite ajuda ao professor.";
      retry.classList.remove("hidden");
    }finally{busy=false;}
  }
  retry.addEventListener("click",resolve);
  resolve();
})();
