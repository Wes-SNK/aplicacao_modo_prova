const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const vm=require("node:vm");
const read=p=>fs.readFileSync(p,"utf8");

test("cadastro tem seletores explícitos e checkbox de exceção acessível",()=>{
 const html=read("professor-shell.html");
 const js=read("alunos.js");
 assert.match(html,/<select id="studentEditSelect"/);
 assert.match(html,/<select id="studentAdminClass"/);
 assert.doesNotMatch(html,/<input id="studentAdminClass"/);
 assert.match(html,/id="studentAllowExtraClasses" type="checkbox"/);
 assert.match(html,/id="studentExtraClassesPanel"/);
 assert.match(js,/teacher_class_options/);
 assert.match(js,/teacher_student_save_with_classes/);
 assert.match(js,/window\.confirm/);
 assert.match(js,/p_confirm_additional:needsConfirm/);
 assert.match(js,/extra_classes/);
 assert.doesNotMatch(js,/trpc\("teacher_student_save",/);
});
test("migração não duplica alunos nem oferece vínculos sem aprovação",()=>{
 const sql=read("migrations/029_multiplas_turmas_alunos.sql");
 assert.match(sql,/PRIMARY KEY\(student_id,class_group\)/);
 assert.match(sql,/ENABLE ROW LEVEL SECURITY/);
 assert.match(sql,/REVOKE ALL ON TABLE public\.student_class_memberships/);
 assert.match(sql,/teacher_student_save_with_classes/);
 assert.match(sql,/Confirme explicitamente a alteração dos vínculos adicionais/);
 assert.match(sql,/Não é possível remover vínculo durante tentativa/);
 assert.match(sql,/teacher_class_options/);
 assert.match(sql,/student_lobby_join/);
 assert.match(sql,/student_lobby_enter/);
 assert.match(sql,/teacher_supervision_authorize_all/);
 assert.match(sql,/teacher_supervision_roster_by_class/);
 assert.match(sql,/'class_group',v_target/);
 assert.match(sql,/teacher_dashboard/);
 assert.match(sql,/_archive_final_grade/);
});
test("selecionar aluno, marcar segunda turma e confirmar envia um só cadastro",async()=>{
 class Fake {
  constructor(tag="div"){
   this.tagName=tag;this.children=[];this.listeners={};this.dataset={};
   this.type="";this.value="";this.checked=false;this.disabled=false;this.className="";
   this.attributes={};this._text="";this.hidden=false;
   const state=new Set();this.classList={
    add:x=>state.add(x),remove:x=>state.delete(x),
    contains:x=>state.has(x),
    toggle:(x,force)=>force?state.add(x):state.delete(x)};
  }
  set textContent(value){this._text=String(value);this.children=[];}
  get textContent(){return this._text;}
  append(...nodes){this.children.push(...nodes);}
  appendChild(node){this.children.push(node);}
  add(opt){this.children.push(opt);}
  addEventListener(type,fn){this.listeners[type]=fn;}
  querySelectorAll(selector){
   if(selector!=='input[type="checkbox"]:checked')return [];
   const find=n=>(n.type==="checkbox"&&n.checked?[n]:[])
      .concat(...(n.children||[]).map(find));
   return this.children.flatMap(find);
  }
  focus(){}
 }
 const registry=new Map(),get=id=>{
  if(!registry.has(id))registry.set(id,new Fake());
  return registry.get(id);
 };
 const classList=["1º INF - B","TESTE"];
 const student={id:"stu1",name:"ALUNO CI EDITOR",class_group:"TESTE",
   active:true,extra_classes:[]};
 let confirms=0;const saves=[];
 const mp={
  validTeacherSession:async()=>({access_token:"professor"}),
  rpc:async(name,args,token)=>{
   assert.equal(token,"professor");
   if(name==="teacher_students_list")return [student];
   if(name==="teacher_class_options")return classList;
   if(name==="teacher_student_save_with_classes"){
     saves.push(args);student.extra_classes=args.p_extra_classes;
     student.class_group=args.p_class_group;
     return {ok:true};
   }
   throw Error("RPC inesperada "+name);
  }
 };
 const listeners={};
 const window={
  ModeProva:mp,
  confirm:()=>{confirms++;return true;},
  addEventListener:(event,fn)=>{listeners[event]=fn;},
  dispatchEvent:()=>{}
 };
 get("teacherDashboard").classList.remove("hidden");
 vm.runInNewContext(read("alunos.js"),{
  window,document:{
   body:{dataset:{teacherPage:"alunos"}},
   getElementById:get,createElement:tag=>new Fake(tag)
  },Option:class{constructor(text,value){this.text=text;this.value=value;}},
  Event:class{constructor(type){this.type=type}}
 });
 const settle=async()=>{for(let i=0;i<5;i++)await new Promise(setImmediate);};
 await settle();
 assert.equal(get("studentAdminClass").children.length,3);
 assert.equal(get("studentEditSelect").children.length,2);
 get("studentEditSelect").value="stu1";
 get("studentEditSelect").listeners.change();
 assert.equal(get("studentAdminClass").value,"TESTE");
 get("studentAllowExtraClasses").checked=true;
 get("studentAllowExtraClasses").listeners.change();
 const checkboxes=get("studentExtraClasses").querySelectorAll('input[type="checkbox"]:checked');
 assert.equal(checkboxes.length,0);
 const second=get("studentExtraClasses").children[0].children[0];
 assert.equal(second.value,"1º INF - B");
 second.checked=true;
 await get("studentSave").listeners.click();
 await settle();
 assert.equal(confirms,1);
 assert.equal(saves.length,1);
 assert.equal(saves[0].p_student_id,"stu1");
 assert.equal(saves[0].p_class_group,"TESTE");
 assert.deepEqual(Array.from(saves[0].p_extra_classes),["1º INF - B"]);
 assert.equal(saves[0].p_confirm_additional,true);
 assert.equal(student.extra_classes.length,1);
});
