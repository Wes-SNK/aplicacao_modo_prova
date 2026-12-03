const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const read=p=>fs.readFileSync(path.resolve(__dirname,"..",p),"utf8");

const student=read("student.js");
const lobby=read("lobby.js");
const shell=read("professor-shell.html");
const professor=read("professor.js");
const migration=read("migrations/039_revisao_pos_prova_segura.sql");

test("Prova finalizada consulta revisão própria como o simulado",()=>{
 assert.match(student,/student_exam_review/);
 assert.match(student,/async function finishAfterSubmission/);
 assert.match(student,/review_released/);
 assert.match(student,/Sua resposta registrada:/);
 assert.match(student,/Concluir revisão e voltar à sala de espera/);
 assert.match(read("index.html"),/id="btnRefreshExamReview"/);
});

test("Aluno que voltou ao pátio consegue reabrir revisão sem reabrir tentativa",()=>{
 assert.match(read("index.html"),/id="lobbyReviewButton"/);
 assert.match(read("preview-aluno.html"),/id="lobbyReviewButton"/);
 assert.match(lobby,/mp\.openFinishedReview\?\.\(\)/);
 assert.match(lobby,/reviewToken,pauseForReview/);
 assert.match(student,/window\.ModeProva\.openFinishedReview=openFinishedReview/);
 assert.match(student,/p_lobby_token:lobbyToken/);
});

test("Gabarito é controlado pelo professor e condicionado à finalização",()=>{
 for(const id of ["btnReleaseExamReviewLive","btnReleaseExamReviewSettings","reviewStatusLive","reviewStatusSettings"])
   assert.match(shell,new RegExp('id="'+id+'"'));
 assert.match(professor,/teacher_exam_review_release/);
 assert.match(professor,/window\.confirm\(/);
 assert.match(migration,/a\.status NOT IN \('submitted','auto_submitted'\)/);
 assert.match(migration,/WHEN v_released THEN q\.correct_answer ELSE NULL/);
 assert.match(migration,/WHEN v_released THEN q\.explanation ELSE NULL/);
 assert.match(migration,/REVOKE ALL ON FUNCTION public\.teacher_exam_review_release/);
 assert.doesNotMatch(migration,/UPDATE public\.attempts SET/);
});

test("Prévia do professor contém RPC fictícia de revisão sem chamadas reais",()=>{
 assert.match(read("preview-aluno.js"),/case "student_exam_review":/);
 assert.match(read("preview-aluno.html"),/id="btnRefreshExamReview"/);
});
