Rails.application.routes.draw do
  devise_for :users
  # Self-registration wizard for local governments (public).
  get "register", to: "organization_registrations#show", as: :organization_registration
  post "register", to: "organization_registrations#start"
  patch "register", to: "organization_registrations#update"
  post "register/otp", to: "organization_registrations#send_otp", as: :organization_registration_otp
  post "register/verify", to: "organization_registrations#verify_otp", as: :verify_organization_registration
  post "register/reset", to: "organization_registrations#reset", as: :reset_organization_registration
  get "register/lookup", to: "organization_registrations#lookup", as: :organization_registration_lookup
  get "register/check", to: "organization_registrations#check", as: :organization_registration_check
  namespace :admin do
    get "webhook", to: "webhooks#index", as: :webhook
    resources :organizations, only: %i[index show], constraints: { id: %r{[^/]+} } do
      post :switch, on: :member
    end
    resources :registrations, only: %i[index show] do
      member do
        post :approve
        post :reject
      end
    end
  end
  resource :impersonation, only: :destroy
  resources :users, except: :show
  resource :my_access_area, only: :update
  resource :map_layer_preference, only: :update
  resource :data_layers, only: :show
  resources :library_images, path: "image_library", only: %i[index create update destroy]
  get "image_library/:id/file(/:variant)", to: "library_images#show", as: :library_image_file, constraints: { variant: /thumb/ }
  get "data_layers/population_villages", to: "data_layers#population_villages", as: :population_villages
  post "data_layers/link_village_boundaries", to: "data_layers#link_village_boundaries", as: :link_village_boundaries
  post "data_layers/consumable_movements", to: "consumable_movements#create", as: :consumable_movements
  get "map", to: "dashboard#map", as: :map
  get "area_analysis", to: "dashboard#area_analysis", as: :area_analysis
  get "general_incidents", to: "dashboard#general_incidents", as: :general_incidents
  resources :crop_plots, only: %i[index new create edit update destroy] do
    member { post :crop_cycles, action: :add_crop_cycle }
    member { patch "crop_cycles/:cycle_id", action: :update_crop_cycle, as: :crop_cycle }
    member { delete "crop_cycles/:cycle_id", action: :destroy_crop_cycle, as: :delete_crop_cycle }
    member { get "photos/:photo_id(/:variant)", action: :photo, as: :photo, constraints: { variant: /thumb/ } }
  end
  get "disasters/:incident_id/crop_impact", to: "crop_impacts#show", as: :disaster_crop_impact
  patch "disasters/:incident_id/crop_impact/:plot_id", to: "crop_impacts#update", as: :update_disaster_crop_impact
  get "disasters", to: "dashboard#disasters", as: :disasters
  get "disaster_statistics", to: "disaster_statistics#show", as: :disaster_statistics
  get "report/:token", to: "public_incident_reports#show", as: :public_incident_report
  post "report/:token", to: "public_incident_reports#create"
  get "liff/report/:token", to: "public_incident_reports#liff_show", as: :liff_public_incident_report
  post "liff/report/:token", to: "public_incident_reports#liff_create"
  get "liff/follow/:token/:incident_id", to: "public_incident_reports#liff_follow", as: :liff_follow_public_incident_report
  post "liff/follow/:token/:incident_id", to: "public_incident_reports#follow_existing", as: :follow_existing_public_incident_report
  get "liff", to: "public_incident_reports#liff_bootstrap", as: :liff_bootstrap
  get "liff/tax/:token", to: "public_tax_forms#show", as: :liff_public_tax_form
  post "liff/tax/:token", to: "public_tax_forms#create"
  get "tax/submit/:token", to: "public_tax_forms#show", as: :public_tax_form
  get "report/:token/reverse_geocode", to: "public_incident_reports#reverse_geocode", as: :reverse_geocode_public_incident_report
  get "report/:token/similar_incidents", to: "public_incident_reports#similar_incidents", as: :similar_incidents_public_incident_report
  post "report/:token/similar_incidents/:incident_id/confirm", to: "public_incident_reports#confirm_similar_incident", as: :confirm_similar_incident_public_incident_report
  get "community/:slug", to: "public_communities#show", as: :public_community
  get "incidents/notification", to: "incidents#notification", as: :incident_notification
  get "incidents/map_points", to: "incidents#map_points", as: :incident_map_points
  post "incidents", to: "incidents#create", as: :incidents
  patch "incidents/:id", to: "incidents#update", as: :incident
  delete "incidents/:id", to: "incidents#destroy"
  get "incidents/:id/photos/:photo_id(/:variant)", to: "incidents#photo", as: :incident_photo, constraints: { variant: /thumb/ }
  get "incidents/:id/assessment", to: "incidents#assessment", as: :assessment_incident
  post "incidents/:id/calculate_assessment", to: "incidents#calculate_assessment", as: :calculate_incident_assessment
  get "situation_assessment", to: "incidents#standalone_assessment", as: :situation_assessment
  post "situation_assessment/calculate", to: "incidents#calculate_assessment", as: :calculate_situation_assessment
  resources :contingency_plans, only: %i[create update destroy] do
    post :versions, action: :add_version, on: :member, as: :versions
    patch "versions/:version", action: :update_version, on: :member, as: :update_version
  end
  post "incidents/:id/progress", to: "incidents#add_progress", as: :incident_progress
  post "incidents/:id/assessments", to: "incidents#assess", as: :incident_assessments
  patch "incidents/:id/plans/:version", to: "incidents#update_plan", as: :update_incident_plan
  patch "incidents/:id/activate_plan", to: "incidents#activate_plan", as: :activate_incident_plan
  patch "incidents/:id/acknowledge", to: "incidents#acknowledge", as: :acknowledge_incident
  patch "incidents/:id/promote_to_disaster", to: "incidents#promote_to_disaster", as: :promote_incident_to_disaster
  get "resource_rules", to: "dashboard#resource_rules", as: :resource_rules
  post "resource_rules", to: "resource_rules#create"
  patch "resource_rules/:id", to: "resource_rules#update", as: :resource_rule
  resources :population_imports, only: :create
  resources :population_datasets, only: :destroy
  resources :population_dashboards, only: :show
  resources :smart_imports, only: %i[new create show update] do
    member do
      post :geocode
      post :finalize
    end
  end
  resources :imported_datasets do
    resources :records, controller: "imported_dataset_records", only: %i[update destroy]
    post "records/:record_id/photos", to: "dataset_record_photos#create", as: :record_photos
    get "records/:record_id/photos/:id(/:variant)", to: "dataset_record_photos#show", as: :record_photo, constraints: { variant: /thumb/ }
    delete "records/:record_id/photos/:id", to: "dataset_record_photos#destroy"
    resources :versions, controller: "imported_dataset_versions", only: %i[show create update] do
      post :checkpoint, on: :collection
      get :download, on: :member
      post :restore, on: :member
    end
  end
  resources :dataset_import_drafts, only: %i[create destroy] do
    post :manual, on: :collection
    member do
      post :validate
      get :preview
      post :finalize
    end
  end
  get "dataset_templates/:data_type", to: "data_layers#template", as: :dataset_template
  get "dataset_exports/:data_type(.:format)", to: "data_layers#export", constraints: { format: /xlsx|pdf/ }, as: :dataset_export
  get "imported_datasets/:id/export(.:format)", to: "imported_datasets#export", constraints: { format: /xlsx|pdf/ }, as: :export_imported_dataset
  resources :place_imports, only: :create
  resources :cctv_cameras, except: :show
  resources :gunpai_nodes, except: :destroy do
    member do
      post :rotate_token
      post :revoke
    end
  end
  resources :camera_alerts, only: :index do
    get :summary, on: :collection
    member do
      get "image(/:variant)", action: :image, as: :image, constraints: { variant: /thumb/ }
      post :dismiss
      post :confirm
    end
  end
  patch "gunpai_nodes/:id/cameras/:camera_id", to: "gunpai_nodes#map_camera", as: :map_gunpai_node_camera
  resources :activities
  get "ai", to: "ai_assistant#index", as: :ai_assistant
  namespace :ai do
    resources :sessions, only: %i[index show create update destroy] do
      resources :messages, only: :create
    end
    resources :snippets, only: %i[index create update destroy] do
      member do
        post :run
        post :summarize
      end
    end
  end
  match "send_sms", to: "sms#create", via: %i[get post], as: :send_sms
  get "t/:token", to: "incident_trackings#show", as: :incident_tracking
  resource :sms_settings, only: %i[show update] do
    post :test_message
    post :otp_send
    post :otp_validate
  end
  resource :notification_settings, only: %i[show update] do
    post :test_line
    post :test_mqtt
  end
  resources :notification_channels, except: :show do
    post :test, on: :member
    collection do
      post :telegram_chats
      get :signal_groups
    end
  end
  resources :notification_templates, except: :show do
    patch :activate, on: :member
  end
  get "notification_tests", to: "notification_tests#show", as: :notification_tests
  post "notification_tests", to: "notification_tests#create"
  post "line/webhooks", to: "webhooks/line#create", as: :line_webhook
  post "line/webhooks/citizen/:organization_key", to: "webhooks/citizen_line#create", as: :citizen_line_webhook
  resources :ai_providers, except: :show do
    member do
      post :test
      patch :make_default
    end
  end
  get "settings", to: "settings#index", as: :settings
  resource :system_settings, only: %i[show update] do
    get :status
    post :purge_demo_data
    get :logo
  end
  resource :organization_settings, only: %i[show update] do
    get :public_reporting
    get :pa_channels
    post "pa_channels", action: :create_pa_channel, as: :create_pa_channel
    patch "pa_channels/:id", action: :update_pa_channel, as: :pa_channel
    delete "pa_channels/:id", action: :destroy_pa_channel, as: :destroy_pa_channel
    post :regenerate_public_link
    post :test_citizen_line
    get :public_report_qr
    get :public_community_qr
    get "logo/:key", action: :logo, as: :logo
  end
  # News broadcasts (ข่าวประชาสัมพันธ์/เสียงตามสาย): programmes, generated episodes and public media links.
  resources :broadcast_programs, except: :show do
    post :run, on: :member
  end
  resources :broadcast_intros, only: %i[index create show destroy]
  resources :broadcasts, only: %i[index show update destroy] do
    member do
      post :regenerate
      post :synthesize
      post :publish
      post :image
      get :audio
      get :status
    end
  end
  get "broadcast_media/:token", to: "broadcast_media#show", as: :broadcast_media
  resources :tts_providers, except: :show do
    member do
      post :test
      get :voices
      patch :make_default
    end
  end
  resources :announcements, except: :show do
    get :feed, on: :collection
    member do
      patch :toggle
      post :acknowledge
    end
  end
  scope "projects/finance", module: :project_finance, as: :project_finance do
    get "", to: "overviews#show", as: :overview
    get "new", to: "budgets#new", as: :new_budget
    constraints fiscal_year: /\d{4}/ do
      get ":fiscal_year/edit", to: "budgets#edit", as: :edit_budget
      patch ":fiscal_year", to: "budgets#update", as: :budget
      post ":fiscal_year/periods/:period/:transition", to: "periods#create", as: :period_transition,
           constraints: { period: /plan|q[1-4]/, transition: /submit|approve|unlock|return/ }
      post ":fiscal_year/amendments", to: "amendments#create", as: :amendments
      delete ":fiscal_year/amendments/:id", to: "amendments#destroy", as: :amendment
      post ":fiscal_year/periods/:period/attachments", to: "attachments#create", as: :attachments, constraints: { period: /plan|q[1-4]/ }
      get ":fiscal_year/attachments/:id", to: "attachments#show", as: :attachment
      delete ":fiscal_year/attachments/:id", to: "attachments#destroy"
    end
  end
  resources :projects, except: :show do
    get "photos/:photo_id(/:variant)", action: :photo, on: :member, as: :photo, constraints: { variant: /thumb/ }
  end
  resources :tax_records do
      post :analyze_sign, on: :collection
    get "photos/:photo_id(/:variant)", action: :photo, on: :member, as: :photo, constraints: { variant: /thumb/ }
  end
  get "tax_settings/:year/:tax_type", to: "tax_year_settings#edit", as: :edit_tax_year_setting
  patch "tax_settings/:year/:tax_type", to: "tax_year_settings#update", as: :tax_year_setting
  authenticated :user do
    root "dashboard#index", as: :authenticated_root
  end
  devise_scope :user do
    root to: "devise/sessions#new"
  end
  namespace :api do
    get "terrain_tiles/:z/:x/:y", to: "terrain_tiles#show", constraints: { z: /\d+/, x: /\d+/, y: /\d+/ }
    get "terrain_color_tiles/:z/:x/:y", to: "terrain_tiles#color", constraints: { z: /\d+/, x: /\d+/, y: /\d+/ }
    resources :provinces, only: %i[index show] do
      resources :districts, only: %i[index show]
      resources :subdistricts, only: :index
    end
    resources :subdistricts, only: :show do
      get :locate, on: :collection
      get :search, on: :collection
    end
    resources :dynamic_layers, only: :index
    resources :imported_datasets, only: %i[index show]
    resources :water_stations, only: :index
    resources :fire_hotspots, only: :index
    get "gistda/tiles/:layer/:z/:x/:y", to: "gistda#tile", as: :gistda_tile
    get "gistda/:dataset", to: "gistda#index", as: :gistda
    get "weather", to: "weather#show"
    resources :cctv_cameras, only: :index
    resources :activities, only: :index
    resources :projects, only: :index
    resources :crop_plots, only: :index
    resources :disaster_events, only: :index do
      get :statistics, on: :collection
      get :outlook, on: :collection
    end
    resources :pm25_readings, only: :create
    resources :water_level_readings, only: :create
    resources :location_readings, only: :create
    namespace :gunpai do
      resources :alerts, only: :create
      resource :heartbeat, only: :update
    end
    get "sensors", to: "sensors#index"
    get "sensors/:sensor_type/:sensor_id/readings", to: "sensors#readings", as: :sensor_readings
    resource :access_area, only: :show
    resources :places, only: :index do
      get :usage, on: :collection
    end
    resource :reverse_geocode, only: :show
    resources :analysis_records, only: %i[index create]
  end
end
