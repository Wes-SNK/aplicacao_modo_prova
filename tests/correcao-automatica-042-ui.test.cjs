const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const read=p=>fs.readFileSync(path.resolve(__dirname,"..",p),"utf8");
const migration=read("migrations/042_correcao_automatica_apos_finalizacao.sql");
const student=read("student.js");
const teacher=read("professor.js");
const shell=read("professor-shell.html");

test("Correção completa automática somente depois de finalizar",()=>{
 assert.match(migration,/a\.status NOT IN \('submitted','auto_submitted'\)/);
 assert.match(migration,/v_released:=true/);
 assert.match(migration,/p_session_token uuid DEFAULT NULL/);
 assert.match(migration,/p_lobby_token uuid DEFAULT NULL/);
 assert.match(migration,/WHEN v_released THEN q\.correct_answer ELSE NULL/);
 assert.match(migration,/WHEN v_released THEN q\.explanation ELSE NULL/);
 assert.match(migration,/GRANT EXECUTE ON FUNCTION public\.student_exam_review/);
 assert.doesNotMatch(migration,/FROM public\.exam_review_release/);
 assert.doesNotMatch(migration,/UPDATE public\.attempts|UPDATE public\.answers|UPDATE public\.grade_history/);
});

test("Painel não exige liberar gabarito e opções descrevem a regra correta",()=>{
 assert.doesNotMatch(teacher,/teacher_exam_review_release|refreshReviewStatus|displayReviewStatus|btnReleaseExamReview/);
 assert.doesNotMatch(shell,/btnReleaseExamReview|Liberar gabarito aos concluintes|correção detalhada permanece bloqueada/);
 assert.match(shell,/Prova \(correção após finalizar\)/);
});

test("O aluno revisa nota, gabarito e explicações sem esperar autorização",()=>{
 assert.match(student,/await rpc\("student_exam_review"/);
 assert.match(student,/q\.correct_answer/);
 assert.match(student,/q\.explanation/);
 assert.doesNotMatch(student,/Verificar liberação da correção|O professor ainda não liberou o gabarito/);
 for(const p of ["index.html","preview-aluno.html"]){
  assert.match(read(p),/Verificar resultado e correção/);
  assert.match(read(p),/Revisar minha prova/);
 }
});
