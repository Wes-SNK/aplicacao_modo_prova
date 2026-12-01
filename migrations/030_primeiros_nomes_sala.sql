-- 030: avatares identificados apenas pelo primeiro nome, sem expor nomes completos.
-- Exige token válido da sala; nenhuma leitura direta da tabela de alunos.
CREATE OR REPLACE FUNCTION public.student_lobby_state(p_lobby_token uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_lobby public.exam_lobby;v_exam public.exams;v_peers jsonb;
BEGIN
 SELECT * INTO v_lobby FROM public.exam_lobby WHERE lobby_token=p_lobby_token;
 IF NOT FOUND THEN RAISE EXCEPTION 'Sessão da sala de espera inválida';END IF;
 SELECT * INTO v_exam FROM public.exams WHERE id=v_lobby.exam_id;
 IF NOT EXISTS(SELECT 1 FROM public.exam_supervision WHERE exam_id=v_exam.id AND enabled) THEN
  RAISE EXCEPTION 'Sala de espera desativada';END IF;
 UPDATE public.exam_lobby SET last_seen_at=now(),lobby_allowed=true,
     requested_at=coalesce(requested_at,now())
 WHERE lobby_token=p_lobby_token;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',substr(md5(l.student_id::text),1,10),
  'first_name',split_part(btrim(s.name),' ',1),
  'finished',EXISTS(SELECT 1 FROM public.attempts a
    WHERE a.exam_id=l.exam_id AND a.student_id=l.student_id
      AND a.status IN ('submitted','auto_submitted')),
  'x',l.avatar_x,'y',l.avatar_y,'style',l.avatar_style,
  'emote',l.emote,'self',l.student_id=v_lobby.student_id
 ) ORDER BY l.student_id),'[]'::jsonb) INTO v_peers
 FROM public.exam_lobby l JOIN public.students s ON s.id=l.student_id AND s.active
 WHERE l.exam_id=v_exam.id
 AND l.lobby_allowed AND l.requested_at IS NOT NULL
 AND l.last_seen_at>now()-interval '45 seconds';
 RETURN jsonb_build_object('authorized',v_lobby.authorized,
  'lobby_allowed',true,
  'is_active',public._exam_available(v_exam),
  'peers',v_peers,
  'help_pending',v_lobby.help_requested_at IS NOT NULL AND
    (v_lobby.help_resolved_at IS NULL OR v_lobby.help_resolved_at<v_lobby.help_requested_at),
  'server_time',now());
END;$function$;
