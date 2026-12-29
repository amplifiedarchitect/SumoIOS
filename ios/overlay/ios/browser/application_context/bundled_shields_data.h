// Copyright 2026 Amplified Architect

#ifndef SUMO_IOS_BROWSER_APPLICATION_CONTEXT_BUNDLED_SHIELDS_DATA_H_
#define SUMO_IOS_BROWSER_APPLICATION_CONTEXT_BUNDLED_SHIELDS_DATA_H_

#include "brave/components/brave_component_updater/browser/local_data_files_service.h"

// The data that Shields need beside the filter lists: debounced and cleaned
// URLs, tracking parameters and sites without HTTPS. It ships in the app
// (//brave/ios/app/resources/shields); nothing downloads it.
class BundledShieldsData
    : public brave_component_updater::LocalDataFilesService {
 public:
  BundledShieldsData();
  BundledShieldsData(const BundledShieldsData&) = delete;
  BundledShieldsData& operator=(const BundledShieldsData&) = delete;
  ~BundledShieldsData() override;

  // Hands the data to the observers.
  void Load();
};

#endif  // SUMO_IOS_BROWSER_APPLICATION_CONTEXT_BUNDLED_SHIELDS_DATA_H_
