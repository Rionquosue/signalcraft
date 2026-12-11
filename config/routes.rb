Rails.application.routes.draw do
  root "dashboard#show"

  resource :session, only: %i[new create destroy]

  # Composer and per-platform editing (design specifications/05).
  resources :posts, only: %i[new create edit update] do
    member do
      patch :autosave
      post :archive
      post :restore
    end
  end
  resources :post_targets, only: %i[update] do
    member do
      get :crop_preview
      post :approve_repost
      delete :body, action: :reset_body
      delete :media, action: :reset_media
      post :publish_now
      post :unschedule
      post :cancel
      post :copy
      get :copy_to, action: :copy_to_preview
      post :copy_to
      get :reschedule, action: :reschedule_preview
      post :reschedule
      post :check_status
      get :resolve, action: :resolve_preview
      post :resolve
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

  # Tracked links (design specifications/09).
  get "r/:code" => "redirects#show", as: :tracked_redirect, constraints: { code: /[A-Za-z0-9]{10}/ }

  get "search" => "search#show", as: :search
  get "history" => "history#index", as: :history
  get "calendar" => "calendar#show", as: :calendar
  get "drafts" => "drafts#index", as: :drafts
  get "insights" => "insights#show", as: :insights
  post "insights/costs" => "insights#create_cost", as: :insights_costs

  # Chunked uploads and validated media (design specifications/02); the
  # proxy may route /uploads/* and /media/* to the media role.
  resources :uploads, only: %i[create show] do
    member do
      put "chunks/:sequence", action: :chunk, as: :chunk, constraints: { sequence: /\d+/ }
      post :complete
    end
  end
  get "media" => "media_assets#index", as: :media_assets
  post "media/rescan" => "media_assets#rescan", as: :media_rescan
  post "media/folders" => "media_assets#create_folder", as: :media_folders
  patch "media/:id/file" => "media_assets#move_file", as: :media_asset_file
  delete "media/:id/file" => "media_assets#trash_file"
  post "media/:id/restore" => "media_assets#restore_file", as: :restore_media_asset
  get "media/:id" => "media_assets#show", as: :media_asset
  delete "media/:id" => "media_assets#destroy"
  post "media/:id/retry" => "media_assets#retry", as: :retry_media_asset
  post "media/:id/protection" => "media_assets#protect", as: :media_asset_protection
  delete "media/:id/protection" => "media_assets#unprotect"
  get "fetch/:token" => "media_fetches#show", as: :media_fetch, constraints: { token: /[A-Za-z0-9_-]{20,100}/ }

  # Accounts and connecting them through addons (design specifications/04).
  resources :stores, only: %i[new create edit update destroy] do
    member do
      post :import
      get :codes
      post :codes, action: :create_code
    end
  end
  resources :customers, only: %i[index show destroy] do
    get :export, on: :collection
  end
  resources :accounts, only: %i[index] do
    post :disconnect, on: :member
    resources :profile_links, only: %i[create destroy]
  end
  scope "integrations/:plugin_id", as: :integration, constraints: { plugin_id: /[a-z0-9_-]+/ } do
    post "connect", to: "integrations#connect", as: :connect
    get "callback", to: "integrations#callback", as: :callback
    get "client-metadata.json", to: "integrations#client_metadata", as: :client_metadata, defaults: { format: :json }
    get "credentials/new", to: "integrations#new_credentials", as: :new_credentials
    post "credentials", to: "integrations#create_credentials", as: :credentials
    get "relay/media/:token", to: "relay_media#show", as: :relay_media, constraints: { token: /[A-Za-z0-9_-]{20,100}/ }
    post "relay_links", to: "integrations#create_relay_link", as: :relay_links
    # Relay pull mode (design specifications/10): token-authenticated JSON API.
    scope "relay/v1", controller: :relay_pull, defaults: { format: :json } do
      put "destinations/:destination_id", action: :destination, constraints: { destination_id: /[\w.-]{1,128}/ }
      get "deliveries", action: :deliveries
      post "deliveries/:idempotency_key/result", action: :result
      post "deliveries/:idempotency_key/extend", action: :extend_lease
    end
  end

  # Settings → Plugins (design specifications/05): owner-only.
  get "invitations/:token" => "invitations#show", as: :invitation, constraints: { token: /[A-Za-z0-9_-]{20,100}/ }
  post "invitations/:token" => "invitations#create", constraints: { token: /[A-Za-z0-9_-]{20,100}/ }
  resource :preferences, only: %i[edit update]
  namespace :settings do
    resources :members, only: %i[index update destroy] do
      patch :groups, on: :member
    end
    resources :access_groups, only: %i[create update destroy] do
      post :copy, on: :member
      post :defaults, on: :collection
    end
    resources :invitations, only: %i[create destroy]
    resource :workspace, only: %i[edit update]
    resources :link_domains, only: %i[index create destroy], param: :name, constraints: { name: %r{[^/]+} }
    resources :plugins, only: %i[index edit update] do
      member do
        post :enable
        post :disable
      end
    end
  end

  # Health checks (design specifications/02). /up is Rails' default.
  get "up" => "rails/health#show", as: :rails_health_check
  get "health/live" => "health#live"
  get "health/ready" => "health#ready"
end
