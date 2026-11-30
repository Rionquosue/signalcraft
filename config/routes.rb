Rails.application.routes.draw do
  root "dashboard#show"

  resource :session, only: %i[new create destroy]

  # Composer and per-platform editing (design specifications/05).
  resources :posts, only: %i[new create edit update]
  resources :post_targets, only: %i[update] do
    member do
      delete :body, action: :reset_body
      post :publish_now
      post :unschedule
      post :cancel
      post :copy
    end
  end

  # Queue slots, pause/resume and reordering (design specifications/05).
  resources :channel_queues, only: %i[edit update] do
    member do
      post :pause
      get :resume, action: :resume_preview
      post :resume
    end
    resources :moves, only: %i[new create], controller: "queue_moves"
  end

  # Health checks (design specifications/02). /up is Rails' default.
# Chunked uploads and validated media (design specifications/02); the
# proxy may route /uploads/* and /media/* to the media role.
resources :uploads, only: %i[create show] do
  member do
    put "chunks/:sequence", action: :chunk, as: :chunk, constraints: { sequence: /\d+/ }
    post :complete
  end
end
get "media" => "media_assets#index", as: :media_assets
get "media/:id" => "media_assets#show", as: :media_asset

  get "up" => "rails/health#show", as: :rails_health_check
  get "health/live" => "health#live"
  get "health/ready" => "health#ready"
end
