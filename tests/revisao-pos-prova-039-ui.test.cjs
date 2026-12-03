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

test("Correção automática mantém o controle por finalização, sem liberação manual",()=>{
 const current=read("migrations/041_correcao_automatica_apos_finalizacao.sql");
 assert.match(migration,/a\.status NOT IN \('submitted','auto_submitted'\)/);
 assert.match(migration,/WHEN v_released THEN q\.correct_answer ELSE NULL/);
 assert.match(current,/a\.status NOT IN \('submitted','auto_submitted'\)/);
 assert.match(current,/v_released:=true/);
 assert.doesNotMatch(current,/FROM public\.exam_review_release/);
 assert.doesNotMatch(current,/UPDATE public\.attempts SET/);
 assert.doesNotMatch(shell,/btnReleaseExamReviewLive|btnReleaseExamReviewSettings/);
 assert.doesNotMatch(professor,/teacher_exam_review_release|releaseExamReview/);
});

test("Prévia do professor contém RPC fictícia de revisão sem chamadas reais",()=>{
 assert.match(read("preview-aluno.js"),/case "student_exam_review":/);
 assert.match(read("preview-aluno.html"),/id="btnRefreshExamReview"/);
});
