-- Schema mínimo para testes transacionais de integração em PostgreSQL isolado.
-- Nunca execute este bootstrap em produção; use apenas no contêiner CI.
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $fn$
 SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$fn$;
GRANT USAGE ON SCHEMA public,auth TO anon,authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon,authenticated;

CREATE TABLE public.students(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 access_code text,
 name text NOT NULL,
 class_group text,
 active boolean NOT NULL DEFAULT true,
 created_at timestamptz DEFAULT now()
);
CREATE TABLE public.exams(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 slug text NOT NULL UNIQUE,title text NOT NULL,
 is_active boolean NOT NULL DEFAULT false,
 duration_minutes integer,
 max_occurrences integer NOT NULL DEFAULT 3,
 opens_at timestamptz,closes_at timestamptz,
 created_at timestamptz DEFAULT now(),
 assessment_mode text NOT NULL DEFAULT 'exam'
);
CREATE TABLE public.questions(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 exam_id uuid NOT NULL REFERENCES public.exams(id),
 position integer NOT NULL,type text NOT NULL,
 stem text NOT NULL,options jsonb NOT NULL DEFAULT '[]'::jsonb,
 correct_answer text,points numeric NOT NULL DEFAULT 1,
 active boolean NOT NULL DEFAULT true,
 explanation text,difficulty text,
 UNIQUE(exam_id,position)
);
-- Estrutura mínima da biblioteca e dos presets para os testes 024.
CREATE TABLE public.exam_presets(
 exam_id uuid PRIMARY KEY REFERENCES public.exams(id) ON DELETE CASCADE,
 created_by uuid NOT NULL,
 archived boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.question_bank(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 subject text NOT NULL DEFAULT 'Geral',
 topic text,stem text NOT NULL,options jsonb NOT NULL,
 correct_answer text NOT NULL,explanation text,
 points numeric NOT NULL DEFAULT 1,
 source_label text NOT NULL DEFAULT 'Criada no banco',
 source_question_id uuid,
 fingerprint text NOT NULL UNIQUE,
 created_at timestamptz NOT NULL DEFAULT now(),
 difficulty text
);
CREATE TABLE public.attempts(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 exam_id uuid NOT NULL REFERENCES public.exams(id),
 student_id uuid NOT NULL REFERENCES public.students(id),
 session_token uuid NOT NULL DEFAULT gen_random_uuid(),
 status text NOT NULL DEFAULT 'ready',
 created_at timestamptz DEFAULT now(),
 started_at timestamptz,submitted_at timestamptz,
 last_seen_at timestamptz NOT NULL DEFAULT now(),
 occurrences integer NOT NULL DEFAULT 0,
 score numeric,max_score numeric,
 user_agent text,submission_reason text,
 resume_allowed boolean NOT NULL DEFAULT false,
 review_flags jsonb NOT NULL DEFAULT '{}'::jsonb,
 UNIQUE(exam_id,student_id)
);
CREATE TABLE public.answers(
 attempt_id uuid NOT NULL REFERENCES public.attempts(id) ON DELETE CASCADE,
 question_id uuid NOT NULL REFERENCES public.questions(id),
 answer jsonb NOT NULL,saved_at timestamptz DEFAULT now(),
 PRIMARY KEY(attempt_id,question_id)
);
CREATE TABLE public.exam_events(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 attempt_id uuid NOT NULL REFERENCES public.attempts(id) ON DELETE CASCADE,
 event_type text NOT NULL,
 counted boolean NOT NULL DEFAULT true,
 occurred_at timestamptz DEFAULT now(),
 question_id uuid,details jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE FUNCTION public._exam_available(e public.exams)
RETURNS boolean LANGUAGE sql STABLE
AS $fn$ SELECT e.is_active AND
 (e.opens_at IS NULL OR now()>=e.opens_at)
 AND (e.closes_at IS NULL OR now()<=e.closes_at) $fn$;
CREATE FUNCTION public._valid_objective_options(
 p_options jsonb,p_answer text
) RETURNS boolean LANGUAGE sql IMMUTABLE
AS $fn$ SELECT jsonb_typeof(p_options)='array'
 AND jsonb_array_length(p_options) IN (4,5)
 AND p_answer IN ('A','B','C','D','E') $fn$;
CREATE FUNCTION public._grade_attempt(p_attempt_id uuid)
RETURNS TABLE(score numeric,max_score numeric) LANGUAGE sql
AS $fn$ SELECT 1::numeric,1::numeric $fn$;

-- A consulta resumida de questões, criada nas migrações iniciais em produção,
-- é reproduzida para permitir testes das RPCs de edição no contêiner isolado.
CREATE OR REPLACE FUNCTION public.teacher_questions(p_exam_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='public' AS $fn$
DECLARE e public.exams; qs jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado';END IF;
 SELECT * INTO e FROM public.exams WHERE slug=p_exam_slug;
 IF NOT FOUND THEN RAISE EXCEPTION 'Avaliação não encontrada';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
 'id',q.id,'position',q.position,'stem',q.stem,'options',q.options,
 'correct_answer',q.correct_answer,'points',q.points,'difficulty',q.difficulty,
 'active',q.active) ORDER BY q.position),'[]'::jsonb) INTO qs
 FROM public.questions q WHERE q.exam_id=e.id;
 RETURN jsonb_build_object(
 'locked',EXISTS(SELECT 1 FROM public.attempts WHERE exam_id=e.id),
 'questions',qs);
END;$fn$;
