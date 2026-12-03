const test=require("node:test");
const assert=require("node:assert/strict");
const vm=require("node:vm");
const fs=require("node:fs");
const path=require("node:path");
const source=fs.readFileSync(path.join(__dirname,"..","student.js"),"utf8");
const lobby=fs.readFileSync(path.join(__dirname,"..","lobby.js"),"utf8");
const extract=(text,start,end)=>{
 const a=text.indexOf(start),b=text.indexOf(end,a+start.length);
 assert.ok(a>=0 && b>a,"Trecho não encontrado: "+start);
 return text.slice(a,b);
};

test("Retomar prova já finalizada mostra a nota em vez de mandar direto ao pátio",async()=>{
 const f=extract(source,"  async function tryResume() {","  async function enterWithName() {");
 const calls=[],screen=[];
 const elements={postExamMessage:{textContent:""}};
 const state={assessmentMode:"exam",active:true,sessionToken:null};
 const context={
  localStorage:{getItem:()=>JSON.stringify({sessionToken:"ci-session"})},
  state,
  CACHE_KEY:"session",
  rpc:async(name)=>{
   calls.push(name);
   return name==="resume_attempt"?
     {status:"submitted",session_token:"ci-session",assessment_mode:"exam"}:
     {status:"submitted",assessment_mode:"exam",score:8.25,max_score:10,review_released:false};
  },
  hydrate:data=>{state.sessionToken=data.session_token;state.assessmentMode=data.assessment_mode;},
  rememberPendingReview:()=>calls.push("rememberPendingReview"),
  finishUi:(message,result)=>screen.push({message,result}),
  ownAnswersPreview:()=>({score:null}),
  clearSessionCache:()=>calls.push("clearSessionCache"),
  $:id=>elements[id]
 };
 vm.createContext(context);
 vm.runInContext(f,context);
 assert.equal(await context.tryResume(),true);
 assert.equal(screen.length,1);
 assert.equal(screen[0].result.score,8.25);
 assert.ok(!calls.includes("clearSessionCache"),"Não pular resultado para entrar no pátio");
 assert.ok(calls.includes("student_exam_review"));
});

test("Nota do submit_attempt aparece antes da consulta de revisão e não depende da rede",async()=>{
 const f=extract(source,"  async function finishAfterSubmission(", "  async function openFinishedReview(");
 const rendered=[];
 let resolveReview;
 const pending=new Promise(resolve=>{resolveReview=resolve;});
 const ctx={
  state:{assessmentMode:"exam",sessionToken:"secret"},
  rememberPendingReview:()=>rendered.push("session"),
  ownAnswersPreview:data=>({score:data.score,max_score:data.max_score,review_released:false}),
  finishUi:(message,data)=>rendered.push(["finish",data.score]),
  rpc:()=>pending,
  $:id=>({classList:{contains:()=>false,toggle:()=>{}},textContent:""}),
  renderSimulationResult:()=>rendered.push("reviewRendered")
 };
 vm.createContext(ctx);
 vm.runInContext(f,ctx);
 const action=ctx.finishAfterSubmission("Finalizada",{score:7.75,max_score:10});
 assert.deepEqual(rendered,["session",["finish",7.75]]);
 resolveReview({score:7.75,max_score:10,review_released:false});
 await action;
 assert.ok(rendered.includes("reviewRendered"));
});

test("Recarregar a página antes de retornar ao pátio recupera o resultado por token",async()=>{
 const f=extract(source,"  async function resumePendingReview()", "  async function boot()");
 const view=[];
 const ctx={
  isTeacherPreview:false,
  sessionStorage:{getItem:()=>JSON.stringify({sessionToken:"private-token",assessmentMode:"exam"})},
  PENDING_REVIEW_KEY:"pending-review",
  state:{},
  rpc:async(name,payload)=>{
   assert.equal(name,"student_exam_review");
   assert.equal(payload.p_session_token,"private-token");
   return {score:9,max_score:10,status:"submitted",assessment_mode:"exam",review_released:false};
  },
  finishUi:(message,data)=>view.push(data)
 };
 vm.createContext(ctx);
 vm.runInContext(f,ctx);
 assert.equal(await ctx.resumePendingReview(),true);
 assert.equal(view[0].score,9);
 assert.equal(ctx.state.active,false);
 assert.match(source,/clearPendingReview\(\);\s*showScreen\("screenLobby"\)/);
});

test("Pátio recupera apenas a própria nota após conclusão confirmada",async()=>{
 const f=extract(lobby,"  async function loadCompletedGrade(){","  function makeAvatar() {");
 const shown={textContent:"",classList:{remove(){}}};
 const calls=[];
 const ctx={
  postCompleted:true,onScreen:true,token:"lobby-own-token",gradeRequestedForToken:null,
  mp:{teacherPreview:false,rpc:async(name,args)=>{
    calls.push([name,args]);
    return {score:6.5,max_score:10};
  }},
  window:{ModoProvaGrades:{display:(s,m)=>s+" / "+m}},
  $:()=>shown
 };
 vm.createContext(ctx);vm.runInContext(f,ctx);
 await ctx.loadCompletedGrade();
 assert.match(shown.textContent,/6\.5 \/ 10/);
 assert.equal(calls.length,1);
 assert.equal(calls[0][1].p_lobby_token,"lobby-own-token");
 await ctx.loadCompletedGrade();
 assert.equal(calls.length,1,"Não consultar novamente a cada poll");
 ctx.postCompleted=false;ctx.token="another-token";
 await ctx.loadCompletedGrade();
 assert.equal(calls.length,1,"Não consultar dados de alunos com tentativa aberta");
});

test("A tela de revisão pode verificar a nota novamente se a rede falhar",()=>{
 assert.match(source,/simulationData\?\.review_released===true/);
 assert.match(source,/simulationData\?\.score==null\?"Verificar resultado"/);
 assert.match(source,/pendingReview=await resumePendingReview\(\)/);
 assert.match(lobby,/if\(postCompleted\)void loadCompletedGrade\(\)/);
 assert.match(lobby,/if\(!wasCompleted&&postCompleted\)void loadCompletedGrade\(\)/);
});
