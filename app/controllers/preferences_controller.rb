# frozen_string_literal: true

# Display preferences (design specifications/11-6): each person's display
# timezone and time format, used wherever times are shown.
class PreferencesController < ApplicationController
  def edit
    @user = current_user
  end

  def update
    @user = current_user
    if @user.update(params.require(:user).permit(:timezone, :time_format))
      redirect_to edit_preferences_path, notice: "Preferences saved."
    else
      flash.now[:alert] = @user.errors.full_messages.to_sentence
      render :edit, status: :unprocessable_content
    end
  end
end

#
# ============================================================================
# GLOSSARY: PreferencesController
# ============================================================================
#
# PreferencesController (this file)
#   edit
#   update
