/* Contratos DOM e navegação do painel com três visualizações. */
const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const vm=require("node:vm");
const root=path.resolve(__dirname,"..");
const read=p=>fs.readFileSync(path.join(root,p),"utf8");
const source=read("teacher-dashboard-views.js");
const html=read("professor-shell.html");

function environment(){
 const ids=new Map(),calls=[],downloads=[],timers=[];
 const events=new Map();
 class Node {
   constructor(){
     this.dataset={};this.children=[];this.options=[];this.value="";
     this.events={};this.attributes={};this.disabled=false;this.tabIndex=0;
     this.classes=new Set();
     this.classList={
       add:k=>this.classes.add(k),
       remove:k=>this.classes.delete(k),
       toggle:(k,on)=>on?this.classes.add(k):this.classes.delete(k),
       contains:k=>this.classes.has(k)
     };
     this._text="";
   }
   set textContent(t){
     this._text=String(t);
     if(t===""){this.children=[];this.options=[];}
   }
   get textContent(){return this._text;}
   setAttribute(k,v){this.attributes[k]=String(v);}
   getAttribute(k){return this.attributes[k];}
   addEventListener(k,cb){this.events[k]=cb;}
   appendChild(n){this.children.push(n);}
   add(n){this.options.push(n);}
   querySelector(q){if(q==="tbody")return get("tableBody");throw Error("selector "+q);}
   focus(){}
 }
 function get(id){if(!ids.has(id))ids.set(id,new Node());return ids.get(id);}
 const tabs=["live","results","history"].map(v=>{
   const tab=new Node();tab.dataset.viewTarget=v;return tab;
 });
 const panes=["live","live","live","results","history"].map(v=>{
   const pane=new Node();pane.dataset.controlView=v;return pane;
 });
 get("generalHistoryPageSize").value="20";
 const sample=Array.from({length:24},(_,i)=>({
   student_name:i%2?"ALUNO BETA":"ALUNO ALFA",
   class_group:i%2?"TURMA B":"TURMA A",
   exam_title:i%2?"Prova":"Simulado",
   exam_slug:i%2?"prova":"simulado",
   attempt_id:"fake-"+i,status:"submitted",score:8,max_score:10,
   submitted_at:"2026-12-03T14:00:00Z",submission_reason:"submitted"
 }));
 const window={
   ModeProva:{
     validTeacherSession:async()=>({access_token:"professor"}),
     rpc:async(name,args,token)=>{
       assert.equal(name,"teacher_grade_history_overview");
       assert.equal(token,"professor");
       calls.push(args);
       let selected=sample;
       if(args.p_search)selected=selected.filter(x=>x.student_name.toLowerCase().includes(args.p_search.toLowerCase()));
       if(args.p_class_group)selected=selected.filter(x=>x.class_group===args.p_class_group);
       if(args.p_exam_slug)selected=selected.filter(x=>x.exam_slug===args.p_exam_slug);
       const size=Math.min(args.p_page_size,100);
       return {total:selected.length,page:args.p_page,page_size:size,
         total_pages:Math.max(1,Math.ceil(selected.length/size)),
         rows:selected.slice((args.p_page-1)*size,args.p_page*size),
         classes:["TURMA A","TURMA B"],
         exams:[{slug:"prova",title:"Prova"},{slug:"simulado",title:"Simulado"}]};
     },
     formatDateTime:x=>String(x),
     downloadText:(...args)=>downloads.push(args)
   },
   ModoProvaGrades:{display:(a,b)=>a+"/"+b,toTen:(a,b)=>a*10/b},
   addEventListener:(k,cb)=>events.set(k,cb),
   dispatchEvent:()=>{}
 };
 const document={
   body:{dataset:{teacherPage:"painel"}},
   querySelectorAll:q=>q==="[data-view-target]"?tabs:
     q==="[data-control-view]"?panes:[],
   getElementById:get,
   createElement:()=>new Node()
 };
 const context={window,document,Option:class{constructor(label,value){this.label=label;this.value=value;}},
   Event:class{constructor(name){this.type=name;}},setTimeout:f=>{timers.push(f);return timers.length;},
   clearTimeout:()=>{},Date};
 vm.runInNewContext(source,context,{filename:"teacher-dashboard-views.js"});
 const click=async tab=>{
   tabs.find(x=>x.dataset.viewTarget===tab).events.click();
   await Promise.resolve();await Promise.resolve();await Promise.resolve();await Promise.resolve();
 };
 return {ids,get,tabs,panes,calls,downloads,timers,click,events};
}

test("As três visualizações têm navegação e filtros próprios",()=>{
 for(const name of ["controlTabLive","controlTabResults","controlTabHistory",
   "supervisionPanel","resultsView","generalHistoryView","generalHistoryTable",
   "generalHistoryClass","generalHistoryExam","generalHistorySearch",
   "generalHistoryPageSize","generalHistoryExport"]){
   assert.match(html,new RegExp('id="'+name+'"'));
 }
 assert.match(read("teacher-pages.js"),/loadScript\("teacher-dashboard-views\.js"\)/);
 assert.match(read("styles.css"),/teacher-control-view-hidden\{display:none!important/);
});
test("Inicialização é leve; consulta histórica só acontece sob demanda",async()=>{
 const env=environment();
 assert.equal(env.calls.length,0);
 assert.equal(env.tabs[0].getAttribute("aria-selected"),"true");
 await env.click("results");
 assert.equal(env.calls.length,0);
 assert.equal(env.panes.at(-2).classList.contains("teacher-control-view-hidden"),false);
 assert.equal(env.panes.at(-1).classList.contains("teacher-control-view-hidden"),true);
 await env.click("history");
 assert.equal(env.calls.length,1);
 assert.equal(env.get("tableBody").children.length,20);
 assert.equal(env.get("generalHistoryPageLabel").textContent,"Página 1 de 2");
 assert.equal(env.panes.at(-1).classList.contains("teacher-control-view-hidden"),false);
});
test("Histórico geral filtra turmas e pagina sem perder outras avaliações",async()=>{
 const env=environment();
 await env.click("history");
 env.get("generalHistoryNext").events.click();
 for(let i=0;i<4;i++)await Promise.resolve();
 assert.equal(env.calls.at(-1).p_page,2);
 assert.equal(env.get("tableBody").children.length,4);
 env.get("generalHistoryClass").value="TURMA B";
 env.get("generalHistoryClass").events.change();
 for(let i=0;i<5;i++)await Promise.resolve();
 assert.equal(env.calls.at(-1).p_class_group,"TURMA B");
 assert.equal(env.get("tableBody").children.length,12);
});
test("Exportação abrange todo o filtro e mantém histórico somente leitura",async()=>{
 const env=environment();
 await env.click("history");
 env.get("generalHistoryExport").events.click();
 for(let i=0;i<8;i++)await Promise.resolve();
 assert.equal(env.downloads.length,1);
 assert.equal(env.downloads[0][0],"historico-geral-avaliacoes.csv");
 assert.equal(env.downloads[0][1].split("\r\n").length,25);
 assert.match(source,/teacher_grade_history_overview/);
 assert.doesNotMatch(source,/save_answer|_grade_attempt|DELETE FROM|UPDATE public\.grade_history/);
});
