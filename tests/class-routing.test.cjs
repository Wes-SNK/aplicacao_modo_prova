const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const vm=require("node:vm");
const read=p=>fs.readFileSync(p,"utf8");

test("o servidor tem vínculo único por turma, proteção de troca e roteamento público",()=>{
 const base=read("migrations/025_turma_avaliacao_atual.sql");
 const safety=read("migrations/027_troca_turma_segura.sql");
 const directory=read("migrations/026_diretorio_publico_turmas.sql");
 assert.match(base,/CREATE TABLE public\.class_current_exam/);
 assert.match(base,/class_group text PRIMARY KEY/);
 assert.match(base,/exam_id uuid NOT NULL UNIQUE/);
 assert.match(base,/teacher_class_overview/);
 assert.match(base,/teacher_class_set_exam/);
 assert.match(base,/student_class_entry/);
 assert.match(base,/ENABLE ROW LEVEL SECURITY/);
 assert.match(base,/REVOKE ALL ON TABLE public\.class_current_exam/);
 assert.match(safety,/last_seen_at>now\(\)-interval '45 seconds'/);
 assert.match(safety,/Há tentativas em andamento ou preparadas/);
 assert.match(safety,/UPDATE public\.exam_lobby SET authorized=false/);
 assert.match(directory,/student_class_directory/);
 assert.doesNotMatch(directory,/student_name|correct_answer|grade_history/);
 assert.match(read(".github/workflows/supervision-tests.yml"),/class-routing-db\.sql/);
});

test("portal do professor centra-se na turma e mantém painel, chat, notas e questões",()=>{
 const shell=read("professor-shell.html");
 const loader=read("teacher-pages.js");
 const manager=read("teacher-classes.js");
 for(const item of ["classList","classExamSelect","classSetExam","classMonitorLink",
    "classResultsLink","classQuestionsLink","classStudentLink","classCopyLink"])
  assert.ok(shell.includes('id="'+item+'"'),item);
 for(const item of ["supervisionPanel","teacherChatSection","gradeHistoryTable","questionList"])
  assert.ok(shell.includes('id="'+item+'"'),item);
 assert.match(loader,/turmas:\{title:"Minhas turmas"/);
 assert.match(loader,/await loadScript\("teacher-classes\.js"\)/);
 assert.match(loader,/if\(!session\?\.access_token\)\{goToLogin\(\);return;\}/);
 assert.match(manager,/teacher_class_overview/);
 assert.match(manager,/teacher_class_set_exam/);
 assert.match(manager,/sala-espera\.html/);
 assert.match(manager,/painel\.html/);
 assert.match(manager,/questoes\.html/);
 assert.match(manager,/turma\.html\?turma=/);
 assert.doesNotMatch(manager,/student_lobby_enter|submit_attempt|DELETE FROM/);
});

test("endereço principal solicita a turma em vez de abrir a avaliação antiga",()=>{
 const source=read("index.html");
 assert.match(source,/if\(!p\.has\("exame"\)&&!p\.has\("avaliacao"\)\)/);
 assert.match(source,/escolher-turma\.html/);
 assert.match(read("escolher-turma.html"),/class-chooser\.js/);
 assert.match(read("turma.html"),/turma-entry\.js/);
 assert.match(read("teacher-login.js"),/return "turmas\.html"/);
});

test("entrada fixa da turma resolve a avaliação e não recebe nomes em URL",async()=>{
 const source=read("turma-entry.js");
 const elements=new Map();
 function element(id){
  if(!elements.has(id)){
   const hidden=new Set(["hidden"]);
   elements.set(id,{textContent:"",classList:{add:x=>hidden.add(x),remove:x=>hidden.delete(x),
      contains:x=>hidden.has(x)},listeners:{},addEventListener(event,cb){this.listeners[event]=cb;}});
  }
  return elements.get(id);
 }
 const location={search:"?turma=TESTE",destination:null,replace(url){this.destination=url;}};
 let rpcCalls=[];
 vm.runInNewContext(source,{
  window:{location,ModeProva:{rpc:async(name,args)=>{
    rpcCalls.push({name,args});
    return {ready:true,exam_slug:"preset-1234567890abcdef1234567890abcdef"};}}},
  document:{getElementById:element},URLSearchParams,encodeURIComponent
 });
 for(let i=0;i<8;i++)await Promise.resolve();
 assert.deepEqual(Array.from(rpcCalls,x=>x.name),["student_class_entry"]);
 assert.equal(rpcCalls[0].args.p_class_group,"TESTE");
 assert.equal(location.destination,"index.html?exame=preset-1234567890abcdef1234567890abcdef");
 assert.doesNotMatch(location.destination,/ALUNO|nome|TESTE/);
});

test("entrada de uma turma sem avaliação mostra erro e permite repetir",async()=>{
 const source=read("turma-entry.js");
 const nodes=new Map();
 const get=id=>{
  if(!nodes.has(id))nodes.set(id,{textContent:"",classList:{
   add(){},remove(){}},addEventListener(){}});
  return nodes.get(id);
 };
 const location={search:"?turma=SEM-AVALIACAO",destination:null,replace(url){this.destination=url;}};
 vm.runInNewContext(source,{
  window:{location,ModeProva:{rpc:async()=>({
    ready:false,message:"Nenhuma avaliação está preparada para esta turma"})}},
  document:{getElementById:get},URLSearchParams,encodeURIComponent
 });
 for(let i=0;i<8;i++)await Promise.resolve();
 assert.equal(location.destination,null);
 assert.match(get("classEntryMessage").textContent,/Nenhuma avaliação está preparada/);
});

test("página pública escolhe turma sem exibir dados de alunos",async()=>{
 const callbacks=new Map(),nodes=new Map();
 const make=tag=>({
  tagName:tag,children:[],className:"",textContent:"",href:"",
  append(...args){this.children.push(...args);},
  appendChild(el){this.children.push(el);},
  addEventListener(event,fn){callbacks.set(event,fn);},
  classList:{add(){},remove(){}}
 });
 const get=id=>{
  if(!nodes.has(id))nodes.set(id,make("div"));
  return nodes.get(id);
 };
 vm.runInNewContext(read("class-chooser.js"),{
  document:{getElementById:get,createElement:make},
  window:{ModeProva:{rpc:async()=>({classes:[
   {class_group:"TESTE"},{class_group:"1º INF - B"}]})}},
  encodeURIComponent
 });
 for(let i=0;i<8;i++)await Promise.resolve();
 const children=get("publicClassList").children;
 assert.equal(children.length,2);
 assert.equal(children[0].href,"turma.html?turma=TESTE");
 assert.equal(children[1].href,"turma.html?turma=1%C2%BA%20INF%20-%20B");
 assert.match(get("publicClassMessage").textContent,/Selecione a turma/);
});

test("professor seleciona turma, altera avaliação e obtém links coerentes",async()=>{
 const registry=new Map();
 class MockNode{
  constructor(tag="div"){
   this.tagName=tag;this.children=[];this.listeners={};this.dataset={};
   this.textContent="";this.value="";this.disabled=false;this.href="";
   this.classList={add(){},remove(){},toggle(){}};
  }
  append(...nodes){this.children.push(...nodes);}
  appendChild(node){this.children.push(node);}
  add(node){this.children.push(node);}
  setAttribute(name,value){this[name]=value;}
  removeAttribute(name){delete this[name];}
  addEventListener(name,fn){this.listeners[name]=fn;}
 }
 const get=id=>{
   if(!registry.has(id))registry.set(id,new MockNode());
   return registry.get(id);
 };
 const details={
  classes:[
   {class_group:"1º INF - B",student_count:29,exam_slug:"simulado-4bim-1b-2026",
     exam_title:"Simulado",exam_is_active:true,question_count:20,attempt_count:0,help_count:0},
   {class_group:"TESTE",student_count:3,exam_slug:"preset-1234567890abcdef1234567890abcdef",
     exam_title:"Laboratório",exam_is_active:true,question_count:5,attempt_count:0,help_count:0}
  ],
  exams:[
   {slug:"preset-1234567890abcdef1234567890abcdef",title:"Laboratório",question_count:5,is_active:true},
   {slug:"prova-4bim-1b-2026",title:"Prova bimestral",question_count:40,is_active:false}
  ]
 };
 const assignments=[];
 const window={
  ModeProva:{
   validTeacherSession:async()=>({access_token:"sessao-professor"}),
   rpc:async(name,args,token)=>{
    assert.equal(token,"sessao-professor");
    if(name==="teacher_class_overview")return details;
    if(name==="teacher_class_set_exam"){
     assignments.push(args);
     const c=details.classes.find(c=>c.class_group===args.p_class_group);
     c.exam_slug=args.p_exam_slug;c.exam_title="Prova bimestral";
     c.exam_is_active=false;c.question_count=40;
     return {ok:true};
    }
    throw Error("RPC inesperada: "+name);
   }
  },
  location:{search:"?turma=TESTE",
     href:"https://example.org/aplicacao_modo_prova/turmas.html?turma=TESTE"},
  history:{replaceState(){}},
  confirm:()=>true,
  prompt(){}
 };
 const document={
  body:{dataset:{teacherPage:"turmas"}},getElementById:get,
  createElement:tag=>new MockNode(tag)
 };
 vm.runInNewContext(read("teacher-classes.js"),{
  window,document,Option:class{constructor(text,value){this.text=text;this.value=value;}},
  URL,URLSearchParams,encodeURIComponent
 });
 for(let i=0;i<10;i++)await Promise.resolve();
 assert.equal(get("classList").children.length,2);
 assert.equal(get("classExamSelect").value,"preset-1234567890abcdef1234567890abcdef");
 assert.equal(get("classCopyLink").dataset.url,
  "https://example.org/aplicacao_modo_prova/turma.html?turma=TESTE");
 assert.match(get("classMonitorLink").href,/sala-espera\.html\?exame=preset-/);
 get("classExamSelect").value="prova-4bim-1b-2026";
 get("classExamSelect").listeners.change();
 assert.equal(get("classSetExam").disabled,false);
 await get("classSetExam").listeners.click();
 assert.equal(assignments.length,1);
 assert.equal(assignments[0].p_class_group,"TESTE");
 assert.equal(assignments[0].p_exam_slug,"prova-4bim-1b-2026");
 assert.equal(get("classResultsLink").href,"painel.html?avaliacao=prova&turma=TESTE");
 assert.equal(get("classSetExam").disabled,true);
 assert.equal(get("classCopyLink").dataset.url,
  "https://example.org/aplicacao_modo_prova/turma.html?turma=TESTE",
  "O link da turma não deve mudar com a avaliação");
});
