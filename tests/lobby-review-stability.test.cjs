const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const vm=require("node:vm");
const path=require("node:path");
const lobby=fs.readFileSync(path.join(__dirname,"..","lobby.js"),"utf8");
const start=lobby.indexOf("  function updateAccessView() {");
const end=lobby.indexOf("\n  async function poll() {",start);
assert.ok(start>0 && end>start,"Localizar atualização dos controles do pátio");

function mockElement(initialHidden=false){
 const classes=new Set(initialHidden?["hidden"]:[]);
 const counts={class:0,text:0,visibleChanges:0};
 const element={
   disabled:false,
   classList:{
     contains(name){return classes.has(name);},
     remove(name){counts.class++;classes.delete(name);},
     toggle(name,hidden){
       counts.class++;
       const was=classes.has(name);
       if(hidden)classes.add(name);else classes.delete(name);
       if(was!==classes.has(name))counts.visibleChanges++;
     }
   },
   get className(){return [...classes].join(" ");},
   set className(value){counts.class++;classes.clear();String(value).split(" ").filter(Boolean).forEach(x=>classes.add(x));},
   get textContent(){return this._text||"";},
   set textContent(value){counts.text++;this._text=value;},
   counts
 };
 return element;
}

test("Botão de revisão não pisca com consultas repetidas do pátio",()=>{
 const buttons=new Map();
 const el=id=>{
   if(!buttons.has(id))buttons.set(id,mockElement(id==="lobbyReviewButton"||id==="lobbyEnterExam"));
   return buttons.get(id);
 };
 let messages=0;
 const context={
   accessViewKey:null,postCompleted:true,approved:false,busy:false,
   mp:{teacherPreview:false},$:el,
   displayMessage(){messages++;}
 };
 vm.createContext(context);
 vm.runInContext(lobby.slice(start,end),context);
 context.updateAccessView();
 const review=el("lobbyReviewButton");
 assert.equal(review.classList.contains("hidden"),false);
 assert.equal(review.counts.visibleChanges,1);
 assert.equal(messages,1);
 const baseline=JSON.stringify([...buttons.entries()].map(([id,x])=>[id,x.counts]));
 for(let i=0;i<30;i++)context.updateAccessView();
 assert.equal(JSON.stringify([...buttons.entries()].map(([id,x])=>[id,x.counts])),baseline);
 assert.equal(messages,1,"Não reescrever o status a cada poll de dois segundos");
 context.approved=true;context.updateAccessView();
 assert.equal(review.classList.contains("hidden"),false);
 assert.equal(review.counts.visibleChanges,1,"Continua visível após atualizações de autorização");
 context.postCompleted=false;context.approved=false;context.updateAccessView();
 assert.equal(review.classList.contains("hidden"),true);
 assert.equal(review.counts.visibleChanges,2);
});

test("Reinicialização de pátio invalida a chave; botão é ocultado corretamente",()=>{
 assert.match(lobby,/accessViewKey=null/);
 assert.match(lobby,/const key=\[postCompleted,approved,busy,!!mp\.teacherPreview\]\.join\(":"\)/);
 assert.match(lobby,/if\(accessViewKey===key\)return;/);
 for(const file of ["index.html","preview-aluno.html"]){
   const html=fs.readFileSync(path.join(__dirname,"..",file),"utf8");
   assert.match(html,/lobby\.js\?v=20261203-recuperacao-autorizada-1/);
   assert.match(html,/id="lobbyReviewButton" class="primary hidden" type="button">Revisar minha prova<\/button>/);
 }
});
