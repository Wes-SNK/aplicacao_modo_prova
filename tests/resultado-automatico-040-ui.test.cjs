const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const read=file=>fs.readFileSync(path.resolve(__dirname,"..",file),"utf8");

const js=read("student.js");
const lobby=read("lobby.js");
const db=read("migrations/040_resultado_imediato_revisao.sql");

test("Resultado da prova usa nota confirmada pela submissão imediatamente",()=>{
 const fn=js.slice(js.indexOf("async function finishAfterSubmission("),
                   js.indexOf("async function openFinishedReview("));
 assert.match(fn,/if\(isExam\)finishUi\(message,ownAnswersPreview\(submissionResult\)\)/);
 assert.ok(fn.indexOf("finishUi(message,ownAnswersPreview")<
           fn.indexOf("await rpc(\"student_exam_review\""));
 assert.match(js,/finishAfterSubmission\(reason === "time_expired"/);
 assert.match(js,/payload\);/);
 assert.match(js,/score:result\?\.score\?\?null/);
 assert.match(js,/max_score:result\?\.max_score\?\?null/);
 assert.match(js,/Resultado: /);
});

test("Gabarito protegido não impede mostrar a nota do próprio aluno",()=>{
 assert.match(js,/data\.score!=null && data\.max_score!=null/);
 assert.match(js,/if\(!released\)/);
 assert.match(js,/Sua resposta registrada:/);
 assert.match(db,/a\.status NOT IN \('submitted','auto_submitted'\)/);
 assert.match(db,/'score',a\.score/);
 assert.match(db,/'max_score',a\.max_score/);
 assert.match(db,/WHEN v_released THEN q\.correct_answer ELSE NULL/);
 assert.match(db,/WHEN v_released THEN q\.explanation ELSE NULL/);
 assert.doesNotMatch(db,/UPDATE public\.attempts SET/);
});

test("O pátio oferece Revisar minha prova somente para tentativas concluídas",()=>{
 for(const p of ["index.html","preview-aluno.html"]){
   const html=read(p);
   assert.match(html,/id="lobbyReviewButton" class="primary hidden" type="button">Revisar minha prova<\/button>/);
   assert.match(html,/student\.js\?v=20261203-recuperacao-autorizada-1/);
 }
 assert.match(lobby,/const showReview=postCompleted&&!mp\.teacherPreview/);
 assert.match(lobby,/mp\.openFinishedReview\?\.\(\)/);
 assert.match(js,/p_lobby_token:lobbyToken/);
});
