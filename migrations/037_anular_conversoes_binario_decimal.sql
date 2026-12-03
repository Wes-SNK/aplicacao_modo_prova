-- Migração 037: anulação das questões 2, 5 e 22 (conversões binário/decimal)
-- da prova do 4º bimestre. O professor decidiu conceder pontuação integral a
-- todos os estudantes, inclusive respostas em branco, sem alterar o enunciado,
-- o gabarito, respostas existentes nem a nota máxima da prova (0 a 10).
--
-- Anulações são registradas em tabela restrita e consultadas apenas pela
-- função de correção. Outras avaliações permanecem com correção original.

CREATE TABLE IF NOT EXISTS public.exam_question_annulments (
  question_id uuid PRIMARY KEY REFERENCES public.questions(id) ON DELETE RESTRICT,
  exam_id uuid NOT NULL REFERENCES public.exams(id) ON DELETE RESTRICT,
  reason text NOT NULL CHECK (length(btrim(reason))>0),
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.exam_question_annulments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.exam_question_annulments FROM PUBLIC,anon,authenticated;

-- Não modifica as questões publicadas ou a posição das perguntas.
INSERT INTO public.exam_question_annulments(question_id,exam_id,reason)
SELECT q.id,q.exam_id,'Anulação pedagógica da conversão entre sistemas decimal e binário; crédito integral.'
FROM public.questions q JOIN public.exams e ON e.id=q.exam_id
WHERE e.slug='prova-4bim-1b-2026' AND q.position IN (2,5,22)
  AND q.type='objective' AND q.active
ON CONFLICT(question_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public._grade_attempt(p_attempt_id uuid)
RETURNS TABLE(score numeric,max_score numeric)
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE a public.attempts; v_score numeric; v_max numeric;
BEGIN
 SELECT * INTO a FROM public.attempts WHERE id=p_attempt_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Tentativa não encontrada';END IF;
 IF a.status IN ('submitted','auto_submitted') THEN
   RAISE EXCEPTION 'Nota finalizada não pode ser recalculada';
 END IF;
 SELECT coalesce(sum(CASE
   -- Crédito integral às questões anuladas mesmo sem resposta ou com erro.
   WHEN q.type='objective' AND ann.question_id IS NOT NULL THEN q.points
   WHEN q.type='objective' AND ans.answer->>'value'=q.correct_answer THEN q.points
   ELSE 0 END),0),
   coalesce(sum(CASE WHEN q.type='objective' THEN q.points ELSE 0 END),0)
 INTO v_score,v_max FROM public.questions q
 LEFT JOIN public.answers ans ON ans.question_id=q.id AND ans.attempt_id=a.id
 LEFT JOIN public.exam_question_annulments ann
   ON ann.question_id=q.id AND ann.exam_id=q.exam_id
 WHERE q.exam_id=a.exam_id AND q.active;
 IF v_max>0 THEN
   v_score:=round(v_score/v_max*10,2);
 ELSE
   v_score:=0;
 END IF;
 v_max:=10;
 UPDATE public.attempts SET score=v_score,max_score=v_max WHERE id=a.id;
 RETURN QUERY SELECT v_score,v_max;
END;$function$;

-- Falhar se a prova não tiver exatamente as três anulações previstas.
DO $check$
DECLARE v_count integer;v_weight numeric;v_exam uuid;
BEGIN
 SELECT id INTO v_exam FROM public.exams WHERE slug='prova-4bim-1b-2026';
 IF v_exam IS NULL THEN RAISE EXCEPTION 'Prova alvo inexistente';END IF;
 SELECT count(*),sum(q.points) INTO v_count,v_weight
 FROM public.exam_question_annulments ann
 JOIN public.questions q ON q.id=ann.question_id
 WHERE ann.exam_id=v_exam AND q.position IN (2,5,22) AND q.active;
 IF v_count<>3 OR v_weight<>0.75
 THEN RAISE EXCEPTION 'Anulações incompletas: %, pontuação %',v_count,v_weight;END IF;
END;$check$;
