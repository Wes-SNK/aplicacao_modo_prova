/* Gestão de alunos: seleção por lista, turma principal e vínculos excepcionais.
 * Um estudante tem um único ID. Vínculos extras são mantidos no servidor
 * sem duplicar respostas, tentativas ou históricos.
 */
(()=>{
  "use strict";
  const mp=window.ModeProva,$=id=>document.getElementById(id);
  let students=[],classes=[],editing=null,busy=false;

  async function trpc(name,args={}){
    const s=await mp.validTeacherSession();
    if(!s?.access_token)throw Error("Faça login novamente.");
    return mp.rpc(name,args,s.access_token);
  }
  const msg=text=>$("studentManagerMessage").textContent=text;
  const make=(tag,text)=>{
    const node=document.createElement(tag);
    if(text!=null)node.textContent=String(text);
    return node;
  };
  const additional=s=>Array.isArray(s?.extra_classes)?s.extra_classes:[];
  const sameClasses=(a,b)=>JSON.stringify([...a].sort())===JSON.stringify([...b].sort());

  function renderSelectors(){
    const select=$("studentEditSelect"),chosen=editing?.id||"";
    select.textContent="";
    select.add(new Option("Novo aluno — selecione um cadastro para editar",""));
    for(const student of students){
      const details=student.class_group+
        (additional(student).length?" + "+additional(student).join(", "):"");
      select.add(new Option(student.name+" — "+details,student.id));
    }
    select.value=chosen;
    const groupSelect=$("studentAdminClass"),current=groupSelect.value||editing?.class_group||"";
    groupSelect.textContent="";
    groupSelect.add(new Option("Selecione uma turma…",""));
    for(const group of classes)groupSelect.add(new Option(group,group));
    groupSelect.value=classes.includes(current)?current:"";
    renderExtras();
  }
  function selectedExtraClasses(){
    if(!$("studentAllowExtraClasses").checked)return [];
    return [...$("studentExtraClasses").querySelectorAll('input[type="checkbox"]:checked')]
      .map(el=>el.value);
  }
  function renderExtras(selected=additional(editing)){
    const enabled=$("studentAllowExtraClasses").checked;
    $("studentExtraClassesPanel").classList.toggle("hidden",!enabled);
    const container=$("studentExtraClasses");
    container.textContent="";
    const available=classes.filter(group=>group!==$("studentAdminClass").value);
    if(!available.length){
      container.appendChild(make("p","Não há outras turmas cadastradas."));
      return;
    }
    for(const group of available){
      const label=make("label");
      label.className="student-extra-class-option";
      const checkbox=make("input");
      checkbox.type="checkbox";
      checkbox.value=group;
      checkbox.checked=selected.includes(group);
      label.append(checkbox,make("span",group));
      container.appendChild(label);
    }
  }
  async function refresh(){
    if(document.body.dataset.teacherPage!=="alunos"||
      busy||$("teacherDashboard").classList.contains("hidden"))return;
    try{
      const [rows,groups]=await Promise.all([
        trpc("teacher_students_list"),trpc("teacher_class_options")
      ]);
      if(!Array.isArray(rows)||!Array.isArray(groups))throw Error("Dados inesperados.");
      students=rows;classes=[...new Set(groups.filter(g=>typeof g==="string"&&g.trim()))].sort();
      if(editing){
        editing=students.find(s=>s.id===editing.id)||null;
        if(editing){
          $("studentAdminName").value=editing.name;
          $("studentAdminClass").value=editing.class_group||"";
          $("studentAllowExtraClasses").checked=additional(editing).length>0;
        }
      }
      renderSelectors();
      render();
      msg(students.length+" estudante(s) cadastrados. Selecione um aluno ou cadastre um novo.");
    }catch(err){
      msg("Não foi possível carregar alunos ou turmas: "+(err.message||err));
    }
  }
  function render(){
    const area=$("studentAdminRows");area.textContent="";
    const filter=$("studentSearch").value.trim().toLocaleLowerCase("pt-BR");
    const selected=students.filter(s=>
      [s.name,s.class_group,...additional(s)].join(" ")
        .toLocaleLowerCase("pt-BR").includes(filter));
    for(const student of selected){
      const tr=make("tr");
      const classText=student.class_group+
        (additional(student).length?" + "+additional(student).join(", ")+" (adicional)":"");
      for(const value of [student.name,classText,student.active?"Ativo":"Inativo"]){
        tr.appendChild(make("td",value));
      }
      const actions=make("td");actions.className="student-admin-actions";
      const edit=make("button","Editar");edit.type="button";
      edit.className="small secondary";edit.disabled=busy;
      edit.addEventListener("click",()=>startEdit(student));
      const toggle=make("button",student.active?"Inativar":"Reativar");
      toggle.type="button";toggle.disabled=busy;
      toggle.className="small "+(student.active?"danger":"secondary");
      toggle.addEventListener("click",()=>changeStatus(student));
      actions.append(edit,toggle);tr.appendChild(actions);area.appendChild(tr);
    }
    if(!selected.length){
      const tr=make("tr"),td=make("td","Nenhum estudante encontrado.");
      td.colSpan=4;tr.appendChild(td);area.appendChild(tr);
    }
  }
  function startEdit(student){
    editing=student;
    $("studentAdminName").value=student.name;
    $("studentAdminClass").value=student.class_group||"";
    $("studentAllowExtraClasses").checked=additional(student).length>0;
    $("studentSave").textContent="Salvar alterações";
    $("studentCancel").classList.remove("hidden");
    $("studentEditSelect").value=student.id;
    renderExtras();
    $("studentAdminName").focus();
  }
  function cancel(){
    editing=null;
    $("studentAdminName").value="";
    $("studentAdminClass").value="";
    $("studentAllowExtraClasses").checked=false;
    $("studentSave").textContent="Cadastrar aluno";
    $("studentCancel").classList.add("hidden");
    $("studentEditSelect").value="";
    renderExtras([]);
  }
  async function doTask(fn){
    if(busy)return;
    busy=true;$("studentSave").disabled=true;
    try{await fn();}
    catch(err){msg("Não foi possível concluir: "+(err.message||err));}
    finally{busy=false;$("studentSave").disabled=false;render();}
  }
  async function save(){
    const name=$("studentAdminName").value.trim();
    const group=$("studentAdminClass").value;
    const hasExtra=$("studentAllowExtraClasses").checked;
    const extras=selectedExtraClasses().filter(x=>x!==group);
    if(name.length<3||name.length>120||!classes.includes(group)){
      msg("Informe o nome completo e selecione uma turma válida.");return;
    }
    if(hasExtra&&!extras.length){
      msg("Marque pelo menos uma turma adicional ou desmarque o vínculo excepcional.");
      return;
    }
    const previous=additional(editing);
    const changed=!sameClasses(previous,extras);
    const needsConfirm=changed&&(extras.length>0||previous.length>0);
    const primaryChanged=!!editing&&editing.class_group!==group;
    if(needsConfirm||primaryChanged){
      const changes=[];
      if(primaryChanged)changes.push("Trocar turma principal: "+editing.class_group+" → "+group);
      if(needsConfirm)changes.push(extras.length?"Vincular também a: "+extras.join(", "):"Remover vínculos adicionais");
      if(!window.confirm(changes.join("\n")+"\n\n"+
        "O cadastro, as respostas e as notas anteriores serão preservados. "+
        "Alunos com prova efetivamente em andamento só poderão ser transferidos após o encerramento."))return;
    }
    await doTask(async()=>{
      const result=await trpc("teacher_student_save_with_classes",{
        p_student_id:editing?.id||null,p_name:name,p_class_group:group,
        p_extra_classes:extras,p_confirm_additional:needsConfirm
      });
      if(!result?.ok)throw Error("O servidor não confirmou a gravação.");
      cancel();
      msg("Aluno salvo, preservando suas tentativas e notas.");
    });
    await refresh();
    window.dispatchEvent(new Event("modo-prova:students-updated"));
  }
  async function changeStatus(student){
    const active=!student.active;
    if(!window.confirm((active?"Reativar ":"Inativar ")+student.name+
      "? As respostas e notas existentes serão preservadas."))return;
    await doTask(async()=>{
      const result=await trpc("teacher_student_set_active",{
        p_student_id:student.id,p_active:active
      });
      if(!result?.ok)throw Error("Alteração não confirmada.");
      msg("Situação de "+student.name+" atualizada.");
    });
    await refresh();
    window.dispatchEvent(new Event("modo-prova:students-updated"));
  }

  $("studentRefresh").addEventListener("click",refresh);
  $("studentSave").addEventListener("click",save);
  $("studentCancel").addEventListener("click",cancel);
  $("studentSearch").addEventListener("input",render);
  $("studentEditSelect").addEventListener("change",()=>{
    const student=students.find(s=>s.id===$("studentEditSelect").value);
    if(student)startEdit(student);else cancel();
  });
  $("studentAdminClass").addEventListener("change",()=>{
    renderExtras(selectedExtraClasses());
  });
  $("studentAllowExtraClasses").addEventListener("change",()=>{
    renderExtras(selectedExtraClasses().length?selectedExtraClasses():additional(editing));
  });
  window.addEventListener("modo-prova:teacher-ready",refresh);
  window.addEventListener("modo-prova:students-updated",refresh);
  window.addEventListener("modo-prova:teacher-logout",()=>{
    students=[];classes=[];cancel();$("studentAdminRows").textContent="";msg("");
  });
  if(!$("teacherDashboard").classList.contains("hidden"))refresh();
})();
