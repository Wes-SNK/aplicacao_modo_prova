/* Regressão de navegação com DOM/sessão simulados.
 * Impede regressões em que clicar Sala de espera ou Painel volta a Turmas.
 */
const test=require("node:test");
const assert=require("node:assert/strict");
const vm=require("node:vm");
const fs=require("node:fs");
const read=p=>fs.readFileSync(p,"utf8");

const LAB="preset-2f26a0f501cb4560800ae51fb27cfac9";
const data={
 classes:[
  {class_group:"1º INF - B",exam_slug:"simulado-4bim-1b-2026",exam_title:"Simulado"},
  {class_group:"TESTE",exam_slug:LAB,exam_title:"Laboratório"}
 ],
 exams:[]
};
function environment(page,search="",examSlug="4bim-1b-2026",session=true){
 const loaded=[],links=[],areas=[],ids=new Map();
 class Node {
  constructor(tag="div",href=""){
   this.tagName=tag;this.href=href;this.rawHref=href;
   this.dataset={};this.listeners={};this.options=[];
   this.classNames=new Set(["hidden"]);
   this.classList={
    add:n=>this.classNames.add(n),
    remove:n=>this.classNames.delete(n),
    contains:n=>this.classNames.has(n),
    toggle:(n,force)=>force?this.classNames.add(n):this.classNames.delete(n)
   };
   this.innerHTML="";this.textContent="";this.value="";
  }
  addEventListener(n,cb){this.listeners[n]=cb;}
  getAttribute(n){return n==="href"?this.rawHref:this[n];}
  setAttribute(n,v){this[n]=v;}
  add(item){this.options.push(item);}
  append(...nodes){this.children=[...(this.children||[]),...nodes];}
  appendChild(n){this.append(n);}
 }
 const get=id=>{
  if(!ids.has(id))ids.set(id,new Node());
  return ids.get(id);
 };
 for(const [key,file] of Object.entries({
  turmas:"turmas.html",painel:"painel.html",sala:"sala-espera.html",
  questoes:"questoes.html",avaliacoes:"avaliacoes.html",alunos:"alunos.html"
 })){
  const a=new Node("a",file);a.dataset.pageLink=key;
  links.push(a);
 }
 for(const [id,area] of [["teacherClassesPanel","turmas"],["supervisionPanel","sala"],
   ["teacherChatSection","sala"],["attemptsCard","painel"],["gradeHistoryTable","painel"]]){
  const node=new Node();node.id=id;node.dataset.pageArea=area;areas.push(node);
 }
 const filename=page==="sala"?"sala-espera":page;
 const location={
  search,pathname:"/aplicacao_modo_prova/"+filename+".html",
  href:"https://example.org/aplicacao_modo_prova/"+filename+".html"+search,
  replaced:null,replace(url){this.replaced=url;}
 };
 const window={
  location,
  ModeProva:{
   cfg:{examSlug},
   validTeacherSession:async()=>session?{access_token:"teacher"}:null,
   rpc:async(name,args,token)=>{
    assert.equal(name==="teacher_class_overview"||name==="teacher_presets_list",true);
    assert.equal(token,"teacher");
    return name==="teacher_class_overview"?data:[];
   }
  }
 };
 const document={
  body:{dataset:{teacherPage:page},appendChild(node){
    loaded.push(node.src);
    Promise.resolve().then(()=>node.onload?.());
  }},
  getElementById:get,
  querySelector:()=>new Node(),
  querySelectorAll:q=>q==="[data-page-link]"?links:q==="[data-page-area]"?areas:[],
  createElement:()=>new Node()
 };
 const fetch=async()=>({ok:true,text:async()=>"<div id='teacherDashboard'></div>"});
 const context={window,document,fetch,Option:class{
  constructor(label,value){this.label=label;this.value=value;}
 },URLSearchParams,encodeURIComponent};
 vm.runInNewContext(read("teacher-pages.js"),context);
 const settle=async()=>{for(let i=0;i<10;i++)await new Promise(setImmediate);};
 return {window,document,links,areas,loaded,settle,location};
}
test("seleção da turma habilita imediatamente os links de Sala e Painel",async()=>{
 const env=environment("turmas","?turma=TESTE");
 await env.settle();
 assert.equal(env.location.replaced,null);
 assert.equal(typeof env.window.ModeProvaUpdateClassNavigation,"function");
 env.window.ModeProvaUpdateClassNavigation(data.classes[1]);
 const link=k=>env.links.find(a=>a.dataset.pageLink===k).href;
 assert.equal(link("sala"),"sala-espera.html?exame="+LAB+"&turma=TESTE");
 assert.equal(link("painel"),"painel.html?exame="+LAB+"&turma=TESTE");
 assert.equal(link("questoes"),"questoes.html?exame="+LAB+"&turma=TESTE");
 assert.equal(link("turmas"),"turmas.html?turma=TESTE");
 assert.notEqual(link("sala"),link("turmas"));
 assert.notEqual(link("painel"),link("turmas"));
 env.window.ModeProvaUpdateClassNavigation(data.classes[0]);
 assert.equal(link("sala"),"sala-espera.html?avaliacao=simulado&turma=1%C2%BA%20INF%20-%20B");
 assert.equal(link("painel"),"painel.html?avaliacao=simulado&turma=1%C2%BA%20INF%20-%20B");
});
test("Sala de espera antiga sem preset resolve turma antes de abrir o monitoramento",async()=>{
 const env=environment("sala","?turma=TESTE");
 await env.settle();
 assert.equal(env.location.replaced,"sala-espera.html?exame="+LAB+"&turma=TESTE");
});
test("link antigo de sala com preset da turma errada é corrigido",async()=>{
 const env=environment("sala","?avaliacao=simulado&turma=TESTE","simulado-4bim-1b-2026");
 await env.settle();
 assert.equal(env.location.replaced,"sala-espera.html?exame="+LAB+"&turma=TESTE");
});
test("Painel de controle direto sem contexto abre avaliação da turma regular",async()=>{
 const env=environment("painel");
 await env.settle();
 assert.equal(env.location.replaced,"painel.html?avaliacao=simulado&turma=1%C2%BA%20INF%20-%20B");
});
test("Painel contém monitoramento, resultados e ações de tentativa",async()=>{
 const env=environment("painel","?exame="+LAB+"&turma=TESTE",LAB);
 await env.settle();
 assert.equal(env.location.replaced,null);
 assert.equal(env.areas.find(a=>a.id==="supervisionPanel").classList.contains("teacher-area-disabled"),false);
 assert.equal(env.areas.find(a=>a.id==="attemptsCard").classList.contains("teacher-area-disabled"),false);
 assert.equal(env.areas.find(a=>a.id==="teacherChatSection").classList.contains("teacher-area-disabled"),true);
 assert.ok(env.loaded.some(s=>s.startsWith("monitoramento.js?rev=")));
 const shell=read("professor-shell.html"),control=read("professor.js");
 assert.match(shell,/id="attemptsTable"/);
 assert.match(shell,/id="supervisionAuthorizeAll"/);
 assert.match(shell,/id="attemptsEmptyNotice"/);
 assert.match(control,/openResumeAttempt\(r\)/);
 assert.match(control,/openResetAttempt\(r\)/);
 assert.match(control,/teacher_allow_resume_attempt/);
 assert.match(control,/teacher_reset_attempt/);
});
test("Sala dedicada mantém monitoramento e chat",async()=>{
 const env=environment("sala","?exame="+LAB+"&turma=TESTE",LAB);
 await env.settle();
 assert.equal(env.location.replaced,null);
 assert.equal(env.areas.find(a=>a.id==="supervisionPanel").classList.contains("teacher-area-disabled"),false);
 assert.equal(env.areas.find(a=>a.id==="teacherChatSection").classList.contains("teacher-area-disabled"),false);
 assert.ok(env.loaded.some(s=>s.startsWith("monitoramento.js?rev=")));
 assert.ok(env.loaded.some(s=>s.startsWith("chat-professor.js?rev=")));
});
test("sem sessão válida, o painel encaminha ao login sem exibir dados",async()=>{
 const env=environment("painel","?exame="+LAB+"&turma=TESTE",LAB,false);
 await env.settle();
 assert.match(env.location.replaced||"",/^professor\.html\?next=/);
 assert.equal(env.loaded.length,0);
});
