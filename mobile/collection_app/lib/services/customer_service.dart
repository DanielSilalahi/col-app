import 'package:dio/dio.dart';
import '../core/api_client.dart';
import '../models/models.dart';

class CustomerService {
  final _api = ApiClient();

  Future<List<CustomerModel>> getCustomers({String? status}) async {
    final response = await _api.get(
      '/api/customers',
      params: status != null ? {'status': status} : null,
    );
    return (response.data as List)
        .map((e) => CustomerModel.fromJson(e))
        .toList();
  }

  Future<Map<String, dynamic>> getCustomerDetail(int customerId) async {
    final response = await _api.get('/api/customers/$customerId');
    return response.data;
  }
}
