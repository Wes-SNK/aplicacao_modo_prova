const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const read=p=>fs.readFileSync(p,"utf8");
const professor=read("professor.js");
const presets=read("presets.js");
const shell=read("professor-shell.html");
const migration23=read("migrations/023_edicao_questoes_com_alerta.sql");
const migration24=read("migrations/024_adicao_questoes_com_tentativas.sql");

test("tentativas registradas geram aviso, mas não desabilitam edição",()=>{
 assert.match(professor,/questionsHaveAttempts\s*=\s*!!data\.locked/);
 assert.match(professor,/Atenção: esta avaliação já possui tentativas registradas/);
 assert.match(professor,/\$\("btnNewQuestion"\)\.disabled\s*=\s*false/);
 assert.match(professor,/edit\.disabled\s*=\s*false/);
 assert.match(professor,/del\.disabled\s*=\s*false/);
 assert.match(professor,/up\.disabled\s*=\s*index === 0/);
 assert.match(professor,/down\.disabled\s*=\s*index === questionsData\.length - 1/);
 assert.doesNotMatch(professor,/if\s*\(questionsHaveAttempts(?:\s*&&[^)]*)?\)\s*return;/);
 assert.match(shell,/id="questionsLockMessage"[^>]*role="alert"/);
});
test("inclusão do banco e montagem de preset vazio não bloqueiam por tentativas",()=>{
 assert.match(professor,/add\.disabled\s*=\s*duplicate\s*\|\|\s*!\[4,5\]\.includes\(q\.option_count\)/);
 assert.doesNotMatch(professor,/questionsHaveAttempts\s*\|\|\s*duplicate/);
 assert.doesNotMatch(presets,/rec\.question_count === 0 && rec\.attempts_count === 0/);
 assert.match(presets,/presetAutofillAttemptsWarning/);
 assert.match(shell,/id="presetAutofillAttemptsWarning"[^>]*role="alert"/);
});
test("migrações mantêm autenticação e validações, removendo somente bloqueio por tentativas",()=>{
 for(const fn of ["teacher_save_question_v3","teacher_delete_question","teacher_move_question"])
  assert.match(migration23,new RegExp("FUNCTION public\\."+fn+"\\("));
 for(const fn of ["teacher_bank_add_to_exam","teacher_preset_autofill"])
  assert.match(migration24,new RegExp("FUNCTION public\\."+fn+"\\("));
 for(const sql of [migration23,migration24]){
  assert.match(sql,/auth\.uid\(\)\s+IS\s+NULL|auth\.uid\(\)\s+is\s+null/i);
  assert.doesNotMatch(sql,/RAISE EXCEPTION 'Estrutura bloqueada: já existem tentativas registradas'/);
  assert.doesNotMatch(sql,/RAISE EXCEPTION 'Avaliação bloqueada por tentativas já registradas'/);
  assert.doesNotMatch(sql,/RAISE EXCEPTION 'Este preset já possui tentativas: a composição está bloqueada'/);
  assert.doesNotMatch(sql,/\b(?:DELETE FROM|UPDATE)\s+public\.(?:attempts|grade_history)\b/i);
 }
});
test("a renderização real com tentativas mantém botões e alerta disponíveis",()=>{
 const start=professor.indexOf("  function renderQuestionList() {");
 const end=professor.indexOf("  // Banco permanente",start);
 assert.ok(start>0&&end>start);
 const source=professor.slice(start,end);
 const makeNode=()=>({
  children:[],textContent:"",className:"",disabled:false,
  classList:(()=>{
    const values=new Set(["hidden"]);
    return {add:n=>values.add(n),remove:n=>values.delete(n),contains:n=>values.has(n)};
  })(),
  append(...nodes){this.children.push(...nodes);},
  appendChild(node){this.children.push(node);},
  addEventListener(){},
 });
 const ids=new Map();
 const $=id=>{if(!ids.has(id))ids.set(id,makeNode());return ids.get(id)};
 $("assessmentDifficultyFilter").value="";
 const questionsData=[
  {id:"q1",position:1,active:true,stem:"Questão de teste um",points:1,correct_answer:"A",difficulty:"facil"},
  {id:"q2",position:2,active:true,stem:"Questão de teste dois",points:1,correct_answer:"B",difficulty:"media"}
 ];
 const draw=new Function("questionsData","questionsHaveAttempts","difficultyLabels","$","document",
    "moveQuestion","openQuestionEditor","openDeleteQuestion",
    source+"\nreturn renderQuestionList();");
 draw(questionsData,true,{facil:"Fácil",media:"Média"},$,{createElement:makeNode},
   ()=>{},()=>{},()=>{});
 assert.equal($("questionsLockMessage").classList.contains("hidden"),false);
 assert.equal($("btnNewQuestion").disabled,false);
 const firstCard=$("questionList").children[0],actions=firstCard.children[0].children[1];
 assert.equal(actions.children[0].disabled,true,"primeiro item não pode subir além do limite");
 assert.equal(actions.children[1].disabled,false,"reordenação para baixo disponível");
 assert.equal(actions.children[2].disabled,false,"edição disponível");
 assert.equal(actions.children[3].disabled,false,"exclusão disponível");
});
test("CI verifica operações transacionais e preservação do histórico",()=>{
 const workflow=read(".github/workflows/supervision-tests.yml");
 assert.match(workflow,/question-edit-after-attempt\.sql/);
 assert.match(workflow,/question-bank-after-attempt\.sql/);
 assert.match(workflow,/grade-history-db\.sql/);
});
