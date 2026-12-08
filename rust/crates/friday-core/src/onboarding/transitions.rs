use super::jump::JumpStep;
use super::state::{OnboardingState, PreSignInAdvance};
use super::types::{
    ModelPath, NotchCardPhase, OnboardingStage, PermissionStepKind, PreSignInStep, TutorialStep,
};

impl OnboardingState {
    pub fn current_jump_step(&self) -> JumpStep {
        if self.show_skip_win_back {
            return JumpStep::SkipWinBack;
        }
        match self.stage {
            OnboardingStage::PreSignIn(step) => step.to_jump_step(),
            OnboardingStage::NotchPermissions => JumpStep::NotchPermissions,
            OnboardingStage::TourInvite => JumpStep::TourInvite,
            OnboardingStage::Tutorial(step) => step.to_jump_step(),
            OnboardingStage::Completed => JumpStep::Completed,
        }
    }

    pub fn jump(&mut self, step: JumpStep) {
        self.show_skip_win_back = false;
        self.show_permission_guide = false;
        self.out_of_turn_notice = None;
        if let Some(pre) = step.as_pre_sign_in() {
            if pre == PreSignInStep::Hatched {
                self.hatch_completed = true;
            }
            self.stage = OnboardingStage::PreSignIn(pre);
            return;
        }
        if let Some(tut) = step.as_tutorial() {
            if tut == TutorialStep::FridayInterview {
                self.interview_saved = false;
            }
            self.enter_tutorial(tut);
            return;
        }
        match step {
            JumpStep::NotchPermissions => {
                self.is_signed_in = true;
                self.notch_card_phase = NotchCardPhase::PermissionActive;
                self.granted_permissions.clear();
                self.granted_permissions
                    .insert(PermissionStepKind::Microphone);
                self.active_permission_step = PermissionStepKind::ScreenRecording;
                self.show_permission_guide = true;
                self.stage = OnboardingStage::NotchPermissions;
            }
            JumpStep::TourInvite => self.stage = OnboardingStage::TourInvite,
            JumpStep::SkipWinBack => {
                self.enter_tutorial(TutorialStep::VoiceHello);
                self.show_skip_win_back = true;
            }
            JumpStep::Completed => self.stage = OnboardingStage::Completed,
            _ => {}
        }
    }

    pub fn enter_tutorial(&mut self, step: TutorialStep) {
        self.furthest_tutorial_step_index = self.furthest_tutorial_step_index.max(step.index());
        self.stage = OnboardingStage::Tutorial(step);
    }

    pub fn advance_pre_sign_in(&mut self) -> PreSignInAdvance {
        let OnboardingStage::PreSignIn(current) = self.stage else {
            return PreSignInAdvance::None;
        };
        let outcome = self.pre_sign_in_outcome(current);
        if let Some(&next) = PreSignInStep::ALL.get(current.index() + 1) {
            self.stage = OnboardingStage::PreSignIn(next);
            if next == PreSignInStep::Hatched {
                self.hatch_completed = true;
            }
        } else {
            self.complete_local_sign_in();
        }
        outcome
    }

    pub fn opt_out_subagents(&mut self) -> PreSignInAdvance {
        self.friday_chat_opted_out = true;
        self.advance_pre_sign_in()
    }

    fn pre_sign_in_outcome(&self, current: PreSignInStep) -> PreSignInAdvance {
        if current == PreSignInStep::WhereHeardAbout
            && let Some(channel) = self.picked_discovery_channel.clone()
        {
            let trimmed = self.other_discovery_detail.trim();
            let detail = (channel == "other" && !trimmed.is_empty()).then(|| trimmed.to_owned());
            return PreSignInAdvance::DiscoveryPicked { channel, detail };
        }
        if current == PreSignInStep::SkillSelection {
            let chosen = self
                .selected_skill_ids
                .difference(&self.unavailable_skill_ids)
                .cloned()
                .collect();
            return PreSignInAdvance::SkillsChosen(chosen);
        }
        if current == PreSignInStep::Subagents
            && !self.friday_chat_opted_out
            && (!self.friday_chat_installed || !self.omo_installed)
            && !self.subagents_installing
        {
            return PreSignInAdvance::InstallSubagents;
        }
        PreSignInAdvance::None
    }

    pub fn back_pre_sign_in(&mut self) {
        if let OnboardingStage::PreSignIn(cur) = self.stage
            && let Some(prev) = cur
                .index()
                .checked_sub(1)
                .and_then(|i| PreSignInStep::ALL.get(i))
        {
            self.stage = OnboardingStage::PreSignIn(*prev);
        }
    }

    pub fn choose_model_path(&mut self, path: ModelPath, has_handler: bool) {
        if !has_handler {
            self.complete_local_sign_in();
            return;
        }
        self.sign_in_error = None;
        self.waiting_for_model = Some(path);
    }

    pub fn complete_local_sign_in(&mut self) {
        self.sign_in_error = None;
        self.waiting_for_model = None;
        self.is_signed_in = true;
        self.notch_card_phase = NotchCardPhase::PermissionIntro;
        self.active_permission_step = PermissionStepKind::Microphone;
        self.stage = OnboardingStage::NotchPermissions;
    }

    pub fn advance_permission_flow(&mut self, simulate_grant: bool) {
        match self.notch_card_phase {
            NotchCardPhase::SignedOut => {
                self.is_signed_in = true;
                self.notch_card_phase = NotchCardPhase::PermissionIntro;
            }
            NotchCardPhase::PermissionIntro => {
                self.notch_card_phase = NotchCardPhase::PermissionActive;
                self.active_permission_step = PermissionStepKind::Microphone;
                self.show_permission_guide = true;
            }
            NotchCardPhase::PermissionActive => {
                if simulate_grant {
                    self.granted_permissions.insert(self.active_permission_step);
                }
                match self.active_permission_step {
                    PermissionStepKind::Microphone => {
                        self.active_permission_step = PermissionStepKind::ScreenRecording;
                        self.show_permission_guide = true;
                    }
                    PermissionStepKind::ScreenRecording => {
                        self.active_permission_step = PermissionStepKind::Accessibility;
                        self.show_permission_guide = true;
                    }
                    PermissionStepKind::Accessibility => {
                        self.show_permission_guide = false;
                        self.notch_card_phase = NotchCardPhase::Ready;
                        self.stage = OnboardingStage::TourInvite;
                    }
                }
            }
            NotchCardPhase::Ready => {
                self.show_permission_guide = false;
                self.stage = OnboardingStage::TourInvite;
            }
        }
    }

    pub fn start_welcome_tour(&mut self) {
        self.skipped_tour = false;
        self.show_skip_win_back = false;
        self.enter_tutorial(TutorialStep::MicCheck);
    }

    pub fn advance_tutorial(&mut self) {
        let OnboardingStage::Tutorial(cur) = self.stage else {
            return;
        };
        let steps = self.tutorial_steps();
        match steps
            .iter()
            .position(|s| *s == cur)
            .and_then(|i| steps.get(i + 1))
        {
            Some(&next) => self.enter_tutorial(next),
            None => self.stage = OnboardingStage::Completed,
        }
    }

    pub fn back_tutorial(&mut self) {
        if let OnboardingStage::Tutorial(cur) = self.stage {
            let steps = self.tutorial_steps();
            if let Some(&prev) = steps
                .iter()
                .position(|s| *s == cur)
                .and_then(|i| i.checked_sub(1))
                .and_then(|i| steps.get(i))
            {
                self.stage = OnboardingStage::Tutorial(prev);
            }
        }
    }

    pub fn confirm_skip_tour(&mut self) {
        self.show_skip_win_back = false;
        self.skipped_tour = true;
        self.stage = OnboardingStage::Completed;
    }

    pub fn replay_from_beginning(&mut self) {
        let keep_unavailable = self.unavailable_skill_ids.clone();
        let keep_can_talk = self.can_talk;
        let keep_can_drive = self.can_drive;
        *self = Self::new();
        self.unavailable_skill_ids = keep_unavailable;
        self.can_talk = keep_can_talk;
        self.can_drive = keep_can_drive;
    }
}
